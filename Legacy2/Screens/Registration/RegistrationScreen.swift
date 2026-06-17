import SwiftfulRouting
import SwiftUI
import UIKit

// swiftlint:disable:next type_body_length
struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @FocusState private var focus: Field?
    @State private var scrollTarget: Field?
    @StateObject private var viewModel: RegistrationViewModel

    enum Field: Hashable {
        case server
        case customServer
        case username
        case password
        case confirmPassword
        case captcha
    }

    init(viewModel: RegistrationViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(spacing: UIConstants.defaultPadding) {
                    VStack(alignment: .center, spacing: 32) {
                        titleBlock
                        fieldsBlock
                        submitButton
                        Spacer()
                    }
                }
                .padding(.horizontal, UIConstants.defaultPadding)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollTarget)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
            .onChange(of: focus) { _, field in
                guard let field else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { scrollTarget = field }
            }
        }
        .skeleton { viewModel.isLoading }
        .disabled(viewModel.isLoading && viewModel.certificatePrompt == nil)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left"),
                action: {
                    Task {
                        await viewModel.cancel()
                        router.dismissScreen()
                    }
                },
                isEnabled: !viewModel.isLoading
            )
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .background(Color.Material.Background.light.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { focus = nil }
        .sheet(item: $viewModel.certificatePrompt) { prompt in
            CertificateApprovalSheet(
                prompt: prompt,
                approve: {
                    Task { await viewModel.approveCertificate() }
                },
                reject: {
                    Task { await viewModel.rejectCertificate() }
                }
            )
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorText != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.errorText = nil
                    }
                }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorText ?? "")
        }
        .onAppear { focus = .username }
        .onChange(of: viewModel.captchaState) { _, captchaState in
            if captchaState != nil {
                focus = .captcha
            }
        }
        .onDisappear {
            Task { await viewModel.cancel() }
        }
    }

    private var titleBlock: some View {
        VStack(spacing: UIConstants.defaultSpacing) {
            Text(L10n.Registration.title)
                .font(.head1semibold)
                .foregroundStyle(Color.Material.Text.main)
                .fixedSize(horizontal: true, vertical: false)

            Text(L10n.Registration.subtitle)
                .font(.body2)
                .foregroundStyle(Color.Material.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: UIConstants.mediumSpacing) {
                Text(L10n.Registration.alreadyHaveAccount)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)

                Button {
                    router.dismissScreen()
                } label: {
                    Text(L10n.Registration.signIn)
                        .font(.body2)
                        .underline()
                        .foregroundStyle(Color.Material.Text.sub)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    private var fieldsBlock: some View {
        LazyVStack(spacing: UIConstants.inputExternalPadding) {
            SharedInputView(header: L10n.Registration.Server.label) {
                UniversalInputCollection.DropDownMenu(
                    prompt: L10n.Registration.Server.label,
                    elements: viewModel.availableServers,
                    selected: $viewModel.selectedServer,
                    focus: $focus,
                    fieldType: .server
                )
                .onChange(of: viewModel.selectedServer) { _, _ in
                    if viewModel.isManualServer {
                        focus = .customServer
                    } else {
                        viewModel.customServerError = nil
                    }
                }
            }

            if viewModel.isManualServer {
                SharedInputView(
                    header: L10n.Registration.ManualServer.label,
                    info: L10n.Registration.ManualServer.requirements
                ) {
                    UniversalInputCollection.TextField(
                        prompt: L10n.Registration.ManualServer.hint,
                        text: $viewModel.customServer,
                        focus: $focus,
                        fieldType: .customServer,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .next,
                        error: $viewModel.customServerError,
                        action: { focus = .username }
                    )
                    .id(Field.customServer)
                    .onChange(of: viewModel.customServer) { _, _ in
                        viewModel.validateCustomServer()
                    }
                }
            }

            SharedInputView(
                header: L10n.Registration.Username.label,
                info: L10n.Registration.Username.requirements
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Registration.Username.hint,
                    text: $viewModel.username,
                    focus: $focus,
                    fieldType: .username,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .next,
                    error: $viewModel.usernameError,
                    action: { focus = .password }
                )
                .id(Field.username)
                .onChange(of: viewModel.username) { _, _ in
                    viewModel.validateUsername()
                }
            }

            SharedInputView(
                header: L10n.Registration.Password.label,
                info: L10n.Registration.Password.requirements
            ) {
                UniversalInputCollection.SecureField(
                    prompt: L10n.Registration.Password.hint,
                    text: $viewModel.password,
                    focus: $focus,
                    fieldType: .password,
                    submitLabel: .next,
                    error: $viewModel.passwordError,
                    isNewPassword: true,
                    action: { focus = .confirmPassword }
                )
                .id(Field.password)
                .onChange(of: viewModel.password) { _, _ in
                    viewModel.validatePassword()
                }
            }

            SharedInputView(header: L10n.Registration.ConfirmPassword.label) {
                UniversalInputCollection.SecureField(
                    prompt: L10n.Registration.ConfirmPassword.hint,
                    text: $viewModel.confirmPassword,
                    focus: $focus,
                    fieldType: .confirmPassword,
                    submitLabel: .done,
                    error: $viewModel.confirmPasswordError,
                    isNewPassword: true,
                    action: { focus = nil }
                )
                .id(Field.confirmPassword)
                .onChange(of: viewModel.confirmPassword) { _, _ in
                    viewModel.validateConfirmPassword()
                }
            }

            if let captchaState = viewModel.captchaState {
                SharedInputView(header: L10n.Registration.captcha.label) {
                    CaptchaView(captchaState: captchaState) {
                        Task { await viewModel.reloadCaptcha() }
                    }

                    UniversalInputCollection.TextField(
                        prompt: L10n.Registration.captcha.hint,
                        text: $viewModel.captcha,
                        focus: $focus,
                        fieldType: .captcha,
                        contentType: .oneTimeCode,
                        keyboardType: .default,
                        submitLabel: .done,
                        error: $viewModel.captchaError,
                        action: { focus = nil }
                    )
                    .id(Field.captcha)
                }
            }
        }
    }

    private var submitButton: some View {
        Button {
            focus = nil
            Task { await viewModel.submit() }
        } label: {
            Text(L10n.Registration.btn)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(viewModel.isLoading || !viewModel.isInputValid)
        .padding(.top)
    }
}

private struct CaptchaView: View {
    let captchaState: RegistrationCaptchaState
    let refresh: () -> Void

    var body: some View {
        HStack {
            image
            Spacer()
            refreshButton
        }
    }

    @ViewBuilder
    private var image: some View {
        if let imageData = captchaState.imageData, let uiImage = UIImage(data: imageData) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: 60)
        } else if let imageURL = captchaState.imageURL {
            AsyncImage(url: imageURL) { image in
                image
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 60)
            } placeholder: {
                placeholder
            }
        } else if let fallbackURL = captchaState.fallbackURL {
            Link(L10n.Registration.Challenge.fallback, destination: fallbackURL)
                .font(.body2)
                .foregroundStyle(Color.Material.Elements.active)
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        Rectangle()
            .foregroundStyle(Color.Material.Elements.inactive)
            .frame(width: 120, height: 60)
            .skeleton { true }
    }

    private var refreshButton: some View {
        Button {
            refresh()
        } label: {
            HStack(spacing: UIConstants.defaultSpacing) {
                Image(systemName: "arrow.circlepath")
                    .frame(width: 44, height: 44)

                Text(L10n.Registration.captcha.refresh)
                    .font(.body2)
            }
            .foregroundStyle(Color.Material.Elements.active)
        }
    }
}
