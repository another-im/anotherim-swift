import SwiftfulRouting
import SwiftUI
import UIKit

struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var appEnv: AppEnvironment
    @StateObject private var viewModel: RegistrationViewModel
    private let onCompleted: ((BareJID) -> Void)?

    enum Field: Hashable {
        case server
        case customServer
        case username
        case password
        case confirmPassword
        case captcha
    }

    @FocusState private var focus: Field?
    @State private var scrollTarget: Field?

    init(viewModel: RegistrationViewModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onCompleted = onCompleted
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(spacing: UIConstants.Padding.default) {
                    VStack(alignment: .center, spacing: 32) {
                        titleBlock
                        fieldsBlock
                        submitButton
                        Spacer()
                    }
                    .padding(.top, UIConstants.TopBar.height)
                }
                .padding(.horizontal, UIConstants.Padding.default)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollTarget)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
            .onChange(of: focus) { _, field in
                guard let field else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scrollTarget = field
                }
            }
        }
        .skeleton { viewModel.isLoading }
        .navigationBarBackButtonHidden()
        .sharedTopBar(
            title: nil,
            subtitle: nil,
            background: .clear,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .contentShape(Rectangle())
        .onTapGesture {
            focus = nil
        }
        .onChange(of: viewModel.registrationPhase) { _, phase in
            handleRegistrationPhase(phase)
        }
        .onDisappear {
            Task {
                await viewModel.reset()
            }
        }
    }
}

// MARK: - Content
private extension RegistrationScreen {
    var titleBlock: some View {
        VStack(spacing: UIConstants.Spacing.default) {
            Text(L10n.Registration.title)
                .font(.head1semibold)
                .foregroundStyle(Color.Material.Text.main)
                .fixedSize(horizontal: true, vertical: false)

            Text(L10n.Registration.subtitle)
                .font(.body2)
                .foregroundStyle(Color.Material.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: UIConstants.Spacing.medium) {
                Text(L10n.Registration.alreadyHaveAccount)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)

                Button {
                    router.showScreen(.push) { _ in
                        LoginScreen(
                            viewModel: LoginViewModel(appEnv: appEnv),
                            onCompleted: onCompleted
                        )
                    }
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

    var fieldsBlock: some View {
        LazyVStack(spacing: UIConstants.Input.externalPadding) {
            serverField
            manualServerField
            usernameField
            passwordField
            confirmPasswordField
            captchaField
        }
    }

    var serverField: some View {
        SharedInputView(header: L10n.Registration.Server.label) {
            UniversalInputCollection.DropDownMenu(
                prompt: L10n.Registration.Server.label,
                elements: viewModel.availableServers,
                selected: $viewModel.selectedServer,
                focus: $focus,
                fieldType: .server
            )
        }
    }

    @ViewBuilder
    var manualServerField: some View {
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
                    action: {
                        focus = .username
                    }
                )
                .id(Field.customServer)
                .onChange(of: viewModel.customServer) { _, _ in
                    viewModel.validateCustomServer()
                }
            }
        }
    }

    var usernameField: some View {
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
                action: {
                    focus = .password
                }
            )
            .id(Field.username)
            .onChange(of: viewModel.username) { _, _ in
                viewModel.validateUsername()
            }
        }
    }

    var passwordField: some View {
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
                action: {
                    focus = .confirmPassword
                }
            )
            .id(Field.password)
            .onChange(of: viewModel.password) { _, _ in
                viewModel.validatePassword()
                viewModel.validateConfirmPassword()
            }
        }
    }

    var confirmPasswordField: some View {
        SharedInputView(header: L10n.Registration.ConfirmPassword.label) {
            UniversalInputCollection.SecureField(
                prompt: L10n.Registration.ConfirmPassword.hint,
                text: $viewModel.confirmPassword,
                focus: $focus,
                fieldType: .confirmPassword,
                submitLabel: .done,
                error: $viewModel.confirmPasswordError,
                isNewPassword: true,
                action: {
                    focus = nil
                }
            )
            .id(Field.confirmPassword)
            .onChange(of: viewModel.confirmPassword) { _, _ in
                viewModel.validateConfirmPassword()
            }
        }
    }

    @ViewBuilder
    var captchaField: some View {
        if let captchaState = viewModel.captchaState {
            SharedInputView(header: L10n.Registration.Captcha.label) {
                CaptchaView(
                    state: captchaState,
                    reload: {
                        Task {
                            await viewModel.reloadCaptcha()
                        }
                    }
                )

                UniversalInputCollection.TextField(
                    prompt: L10n.Registration.Captcha.hint,
                    text: $viewModel.captcha,
                    focus: $focus,
                    fieldType: .captcha,
                    contentType: .oneTimeCode,
                    keyboardType: .default,
                    submitLabel: .done,
                    error: $viewModel.captchaError,
                    action: {
                        focus = nil
                    }
                )
                .id(Field.captcha)
            }
        }
    }

    var submitButton: some View {
        Button {
            focus = nil
            Task {
                await viewModel.submit()
            }
        } label: {
            Text(L10n.Registration.btn)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!viewModel.isInputValid || viewModel.isLoading)
        .padding(.top)
    }
}

// MARK: - Phase handling
private extension RegistrationScreen {
    func handleRegistrationPhase(_ phase: RegistrationPhase) {
        switch phase {
        case .captchaRequired:
            focus = .captcha

        case .certApprovalRequested(let challenge):
            router.showScreen(.sheet) { _ in
                CertificateApprovalSheet(
                    challenge: challenge,
                    approve: {
                        Task {
                            await viewModel.approveCert()
                        }
                    },
                    reject: {
                        Task {
                            await viewModel.rejectCert()
                        }
                    }
                )
            }

        case .error(let errorMessage):
            router.showAlert(
                .alert,
                title: L10n.Global.error,
                subtitle: errorMessage
            ) {
                Button(L10n.Global.ok, role: .cancel) {
                    Task {
                        await viewModel.reset()
                    }
                }
            }

        case .completed(let bareJID):
            onCompleted?(bareJID)

        case .idle, .inProgress:
            break
        }
    }
}

// MARK: - Captcha
private struct CaptchaView: View {
    let state: RegistrationCaptchaState
    let reload: () -> Void

    var body: some View {
        HStack(spacing: UIConstants.Spacing.default) {
            image
            Spacer()
            VStack(alignment: .trailing, spacing: UIConstants.Spacing.default) {
                // if let fallbackURL = state.fallbackURL {
                //     Link(L10n.Registration.Challenge.fallback, destination: fallbackURL)
                //         .font(.body2)
                // }

                Button(action: reload) {
                    HStack(spacing: UIConstants.Spacing.default) {
                        Image(systemName: "arrow.circlepath")
                            .frame(width: 44, height: 44)

                        Text(L10n.Registration.Captcha.refresh)
                            .font(.body2)
                    }
                    .foregroundStyle(Color.Material.Elements.active)
                }
            }
        }
    }

    @ViewBuilder
    private var image: some View {
        if let imageData = state.imageData, let image = UIImage(data: imageData) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: 80)
        } else if let imageURL = state.imageURL {
            AsyncImage(url: imageURL) { image in
                image
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 60)
            } placeholder: {
                placeholder
            }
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
}
