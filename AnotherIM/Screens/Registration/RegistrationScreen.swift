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
                VStack(spacing: SharedStyle.Padding.default) {
                    VStack(alignment: .center, spacing: 32) {
                        titleBlock
                        fieldsBlock
                        submitButton
                        Spacer()
                    }
                    .padding(.top, SharedStyle.TopBar.height)
                }
                .padding(.horizontal, SharedStyle.Padding.default)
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
            SharedStyle.Colors.Background.light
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
        VStack(spacing: SharedStyle.Spacing.default) {
            Text(.registrationTitle)
                .font(SharedStyle.Fonts.head1semibold)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .fixedSize(horizontal: true, vertical: false)

            Text(.registrationSubtitle)
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: SharedStyle.Spacing.medium) {
                Text(.registrationAlreadyHaveAccount)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.main)

                Button {
                    router.showScreen(.push) { _ in
                        LoginScreen(
                            viewModel: LoginViewModel(appEnv: appEnv),
                            onCompleted: onCompleted
                        )
                    }
                } label: {
                    Text(.registrationSignIn)
                        .font(SharedStyle.Fonts.body2)
                        .underline()
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    var fieldsBlock: some View {
        LazyVStack(spacing: SharedStyle.Input.externalPadding) {
            serverField
            manualServerField
            usernameField
            passwordField
            confirmPasswordField
            captchaField
        }
    }

    var serverField: some View {
        SharedInputView(header: String(localized: .registrationServerLabel)) {
            UniversalInputCollection.DropDownMenu(
                prompt: String(localized: .registrationServerLabel),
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
                header: String(localized: .registrationManualServerLabel),
                info: String(localized: .registrationManualServerRequirements)
            ) {
                UniversalInputCollection.TextField(
                    prompt: String(localized: .registrationManualServerHint),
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
            header: String(localized: .registrationUsernameLabel),
            info: String(localized: .registrationUsernameRequirements)
        ) {
            UniversalInputCollection.TextField(
                prompt: String(localized: .registrationUsernameHint),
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
            header: String(localized: .registrationPasswordLabel),
            info: String(localized: .registrationPasswordRequirements)
        ) {
            UniversalInputCollection.SecureField(
                prompt: String(localized: .registrationPasswordHint),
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
        SharedInputView(header: String(localized: .registrationConfirmPasswordLabel)) {
            UniversalInputCollection.SecureField(
                prompt: String(localized: .registrationConfirmPasswordHint),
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
            SharedInputView(header: String(localized: .registrationCaptchaLabel)) {
                CaptchaView(
                    state: captchaState,
                    reload: viewModel.reloadCaptcha
                )

                UniversalInputCollection.TextField(
                    prompt: String(localized: .registrationCaptchaHint),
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
            viewModel.submit()
        } label: {
            Text(.registrationBtn)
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
            router.showScreen(.sheet) { sheetRouter in
                CertificateApprovalSheet(
                    challenge: challenge,
                    approve: {
                        sheetRouter.dismissScreen()
                        Task {
                            await viewModel.approveCert()
                        }
                    },
                    reject: {
                        sheetRouter.dismissScreen()
                        Task {
                            await viewModel.rejectCert()
                        }
                    }
                )
            }

        case .error(let errorMessage):
            router.showAlert(
                .alert,
                title: String(localized: .globalError),
                subtitle: errorMessage
            ) {
                Button(.globalOk, role: .cancel) {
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
        HStack(spacing: SharedStyle.Spacing.default) {
            image
            Spacer()
            VStack(alignment: .trailing, spacing: SharedStyle.Spacing.default) {
                // if let fallbackURL = state.fallbackURL {
                //     Link(String(localized:).Registration.Challenge.fallback, destination: fallbackURL)
                //         .font(.body2)
                // }

                Button(action: reload) {
                    HStack(spacing: SharedStyle.Spacing.default) {
                        Image(systemName: "arrow.circlepath")
                            .frame(width: 44, height: 44)

                        Text(.registrationCaptchaRefresh)
                            .font(SharedStyle.Fonts.body2)
                    }
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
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
            .foregroundStyle(SharedStyle.Colors.Elements.inactive)
            .frame(width: 120, height: 60)
            .skeleton { true }
    }
}
