import SwiftfulRouting
import SwiftUI
import UIKit

struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @FocusState private var focus: Field?
    @StateObject private var viewModel: RegistrationViewModel

    enum Field: Hashable {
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
                VStack(alignment: .center, spacing: 32) {
                    titleBlock
                    fieldsBlock
                    submitButton
                    Spacer()
                }
                .padding(.top, UIConstants.TopBar.height)
                .padding(.horizontal, UIConstants.Padding.default)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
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
                        Task {
                            await viewModel.reset()
                            router.dismissScreen()
                        }
                    }
                )
            }
        )
        .background(Color.Material.Background.light.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { focus = nil }
        .onAppear { focus = .username }
        .onDisappear {
            Task { await viewModel.reset() }
        }
        .onChange(of: viewModel.registrationPhase) { _, newPhase in
            handleRegistrationPhase(newPhase)
        }
    }

    private var titleBlock: some View {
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
                        LoginScreen(viewModel: .init(appEnv: env))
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

    private var fieldsBlock: some View {
        LazyVStack(spacing: UIConstants.Input.externalPadding) {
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
                .onChange(of: viewModel.password) { _, _ in
                    viewModel.validatePassword()
                    viewModel.validateConfirmPassword()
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
                .onChange(of: viewModel.confirmPassword) { _, _ in
                    viewModel.validateConfirmPassword()
                }
            }

            if let captchaState = viewModel.captchaState {
                SharedInputView(header: "Verification") {
                    CaptchaView(captchaState: captchaState)

                    UniversalInputCollection.TextField(
                        prompt: "Verification code",
                        text: $viewModel.captcha,
                        focus: $focus,
                        fieldType: .captcha,
                        contentType: .oneTimeCode,
                        keyboardType: .default,
                        submitLabel: .done,
                        error: $viewModel.captchaError,
                        action: { focus = nil }
                    )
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
        .disabled(!viewModel.isInputValid || viewModel.isLoading)
        .padding(.top)
    }

    private func handleRegistrationPhase(_ phase: RegistrationPhase) {
        switch phase {
        case .error(let err):
            router.showAlert(
                .alert,
                title: L10n.Global.error,
                subtitle: err
            ) {
                Button(L10n.Global.ok, role: .cancel) {
                    Task { await viewModel.reset() }
                }
            }

        case .certApprovalRequested(let challenge):
            router.showScreen(.sheet) { _ in
                CertificateApprovalSheet(
                    challenge: challenge,
                    approve: {
                        Task { await viewModel.approveCert() }
                    },
                    reject: {
                        Task { await viewModel.rejectCert() }
                    }
                )
            }

        case .captchaRequired:
            focus = .captcha

        case .idle, .startRegistration:
            break
        }
    }
}

private struct CaptchaView: View {
    let captchaState: RegistrationCaptchaState

    var body: some View {
        image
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
            Link("Open verification page", destination: fallbackURL)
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
}
