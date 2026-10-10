import SwiftfulRouting
import SwiftUI

/// Sign-in with a Jabber address and a password (AuthForm). As the app's
/// first screen (`.welcome`, from WelcomeScreen) it also carries the other
/// ways in, ONE-CLIENT.md §3.1's *Link this device*, *Sign in via SSO* and
/// *Create an account*, as quiet buttons under the form; pushed (adding an
/// account from the settings, or from the sign-up) it has a Back button and
/// the sign-up link only.
struct LoginScreen: View {
    enum Presentation: Equatable {
        case pushed
        case welcome(AccountsAvailability)
    }

    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: LoginViewModel
    private let presentation: Presentation
    private let onCompleted: ((BareJID) -> Void)?

    enum Field: Hashable {
        case userJid
        case password
        case websocketURL
    }

    @FocusState private var focus: Field?

    init(viewModel: LoginViewModel, presentation: Presentation = .pushed, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.presentation = presentation
        self.onCompleted = onCompleted
    }

    var body: some View {
        AuthForm.Page {
            AuthForm.Header(title: title, subtitle: subtitle)

            if case .welcome(.allDisabled) = presentation {
                AuthForm.Note(text: String(localized: .accountsDisabledMessage))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 24)
                    .padding(.top, -16)
            }

            fields
            advancedBlock
                .padding(.top, 8)

            if let error = errorMessage {
                AuthForm.ErrorBanner(message: error)
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            AuthForm.PrimaryButton(
                title: String(localized: "Login.Btn.signIn", defaultValue: "Sign in"),
                busyTitle: String(localized: "Login.Btn.busy", defaultValue: "Signing in…"),
                isBusy: viewModel.isLoading,
                isEnabled: viewModel.isInputValid,
                action: submit
            )
            .padding(.top, 20)

            secondaryActions
                .padding(.top, 20)
        }
        .animation(.easeInOut(duration: 0.2), value: errorMessage)
        .modifier(PresentationChrome(presentation: presentation, openSettings: openSettings))
        .onChange(of: viewModel.loginPhase) { _, newPhase in
            switch newPhase {
            case .completed(let bareJID):
                onCompleted?(bareJID)

            case .error:
                focus = .password

            case .idle, .inProgress:
                break
            }
        }
        // A changed answer takes the last error away.
        .onChange(of: viewModel.jidText) { _, _ in clearError() }
        .onChange(of: viewModel.password) { _, _ in clearError() }
        .onDisappear {
            viewModel.reset()
        }
        .onAppear {
            focus = .userJid
        }
    }
}

// MARK: - Content
private extension LoginScreen {
    var title: String {
        String(localized: "Login.signInTitle", defaultValue: "Sign in to another.im")
    }

    var subtitle: String {
        switch presentation {
        case .welcome(.allDisabled):
            String(localized: .accountsDisabledTitle)

        case .welcome:
            String(
                localized: "Login.tagline",
                defaultValue: "Messaging with the people you know, on servers no one owns."
            )

        case .pushed:
            String(localized: "Login.addAccount.subtitle", defaultValue: "Use your Jabber address and password.")
        }
    }

    var isWelcome: Bool {
        if case .welcome = presentation { return true }
        return false
    }

    var errorMessage: String? {
        if case .error(let message) = viewModel.loginPhase { return message }
        return nil
    }

    var fields: some View {
        AuthForm.Group {
            AuthForm.TextRow(
                symbol: "at",
                prompt: String(localized: "Login.Hint.address", defaultValue: "name@example.org"),
                text: $viewModel.jidText,
                focus: $focus,
                field: .userJid,
                contentType: .username,
                keyboardType: .emailAddress,
                submitLabel: .next,
                isDisabled: viewModel.isLoading,
                onSubmit: { focus = .password }
            )

            AuthForm.Divider()

            AuthForm.PasswordRow(
                prompt: String(localized: .loginLabelPassword),
                text: $viewModel.password,
                focus: $focus,
                field: .password,
                submitLabel: .go,
                isDisabled: viewModel.isLoading,
                onSubmit: submit
            )
        }
    }

    /// The WebSocket endpoint, folded away: most servers are found by their
    /// domain (the backend resolves SRV and XEP-0156); one behind a proxy
    /// with nothing published can be named here.
    var advancedBlock: some View {
        VStack(spacing: 8) {
            AuthForm.Disclosure(
                title: String(localized: "Login.advanced", defaultValue: "Advanced"),
                isExpanded: $viewModel.showsAdvanced
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)

            if viewModel.showsAdvanced {
                AuthForm.Group {
                    AuthForm.TextRow(
                        symbol: "network",
                        prompt: String(localized: "Login.Hint.websocketUrl", defaultValue: "wss://example.com/xmpp-websocket"),
                        text: $viewModel.websocketURL,
                        focus: $focus,
                        field: .websocketURL,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .done,
                        isDisabled: viewModel.isLoading,
                        onSubmit: { focus = nil }
                    )
                }

                AuthForm.Note(
                    text: viewModel.websocketURLError ?? String(
                        localized: "Login.websocketUrl.info",
                        defaultValue: "Optional. Only when the server publishes no endpoint: wss://example.com/xmpp-websocket"
                    ),
                    isError: viewModel.websocketURLError != nil
                )
            }
        }
    }

    var secondaryActions: some View {
        VStack(spacing: 4) {
            AuthForm.PromptLink(
                prompt: String(localized: .loginNoAccount),
                link: String(localized: "Welcome.Btn.register", defaultValue: "Create an account"),
                action: openRegistration
            )

            if isWelcome {
                HStack(spacing: 20) {
                    AuthForm.QuietButton(
                        title: String(localized: "Welcome.Btn.linkDevice", defaultValue: "Link this device"),
                        symbol: "qrcode.viewfinder"
                    ) {
                        focus = nil
                        router.showScreen(.sheet) { _ in
                            DeviceLinkScanSheet(env: env)
                        }
                    }

                    AuthForm.QuietButton(
                        title: String(localized: "Welcome.Btn.sso", defaultValue: "Sign in via SSO"),
                        symbol: "person.badge.key"
                    ) {
                        focus = nil
                        router.showScreen(.sheet) { _ in
                            SsoSignInSheet(env: env)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Actions
private extension LoginScreen {
    /// Return on the password, or the button: sign in when the answers will do.
    func submit() {
        guard viewModel.isInputValid, !viewModel.isLoading else {
            if LoginViewModel.makeBareJID(from: viewModel.jidText) == nil {
                focus = .userJid
            }
            return
        }
        focus = nil
        viewModel.startLogin()
    }

    func clearError() {
        if case .error = viewModel.loginPhase {
            viewModel.reset()
        }
    }

    func openRegistration() {
        focus = nil
        router.showScreen(.push) { _ in
            RegistrationScreen(
                viewModel: RegistrationViewModel(appEnv: env),
                onCompleted: onCompleted
            )
        }
    }

    func openSettings() {
        router.showScreen(.push) { _ in
            SettingsScreen(
                viewModel: SettingsViewModel(appEnv: env),
                presentation: .welcome
            )
        }
    }
}

// MARK: - Chrome
/// Pushed: a Back button in the top bar. The first screen: no bar, and the
/// settings' gear when every account is switched off.
private struct PresentationChrome: ViewModifier {
    let presentation: LoginScreen.Presentation
    let openSettings: () -> Void

    @Environment(\.router) private var router

    func body(content: Content) -> some View {
        switch presentation {
        case .pushed:
            content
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

        case .welcome(let availability):
            content
                .navigationBarHidden(true)
                .overlay(alignment: .topTrailing) {
                    if availability == .allDisabled {
                        Button(action: openSettings) {
                            Image(systemName: "gear")
                                .font(SharedStyle.Fonts.icon)
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                                .padding(10)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding()
                    }
                }
        }
    }
}
