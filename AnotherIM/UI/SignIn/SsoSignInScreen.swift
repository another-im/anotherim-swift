import SwiftUI

/// "Sign in through your organisation" (web's `#ssoScreen`), offered only where a broker is configured: the broker
/// (the build's or another typed), Continue starts `SsoLogin` and the broker's page comes up (`SsoWebSheet`); once
/// the account is stored the profile sheet follows, once per account, then `onCompleted` hears of the account.
struct SsoSignInScreen: View {
    @StateObject private var login: SsoLogin

    private let env: AppEnvironment
    private let onCompleted: ((BareJID) -> Void)?

    /// "Another broker…" once touched; until then it follows the setting
    @State private var otherBroker: Bool?
    /// the address typed, once anything was; until then the setting's
    @State private var brokerText: String?
    /// the broker address refused on Continue
    @State private var problem = ""
    @State private var profileTarget: SsoSignedIn?
    @State private var finished = false
    @FocusState private var brokerFocused: Bool

    init(env: AppEnvironment, onCompleted: ((BareJID) -> Void)? = nil) {
        _login = StateObject(wrappedValue: SsoLogin(env: env))
        self.env = env
        self.onCompleted = onCompleted
    }

    var body: some View {
        KitForm {
            Section {
                Picker(String(localized: "SignIn.sso.broker", defaultValue: "Sign-in broker"), selection: otherBinding) {
                    Text(verbatim: host(of: login.defaultBrokerUrl)).tag(false)
                    Text(String(localized: "SignIn.sso.another", defaultValue: "Another broker…")).tag(true)
                }
                .font(SharedStyle.Fonts.body)
                .disabled(login.busy)
                if isOther {
                    TextField(text: textBinding, prompt: Text(verbatim: login.defaultBrokerUrl)) {
                        Text(String(localized: "SignIn.sso.address", defaultValue: "Broker address"))
                    }
                    .font(SharedStyle.Fonts.body)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($brokerFocused)
                    .disabled(login.busy)
                }
            } footer: {
                if isOther {
                    KitSectionNote(
                        text: String(
                            localized: "SignIn.sso.addressHint",
                            defaultValue: "The server that signs you in and hands out the account: https, or plain http on this machine only."
                        ),
                        isProblem: !typedAllowed
                    )
                }
            }

            KitSection(note: String(localized: "SignIn.sso.hint", defaultValue: "The broker signs you in on its own page and hands the account back here.")) {
                VStack(spacing: SharedStyle.Space.x12) {
                    if let error = shownError {
                        SignInProblem(text: error)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if login.stage == .browser {
                        Text(String(localized: "SignIn.sso.browser", defaultValue: "Finish signing in in your browser, then come back here."))
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    } else if login.stage == .exchanging {
                        HStack(spacing: SharedStyle.Space.x12) {
                            ProgressView()
                            Text(String(localized: "SignIn.sso.exchanging", defaultValue: "Setting up your account…"))
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                    if login.busy {
                        Button(String(localized: .globalCancel), role: .cancel) {
                            login.cancel()
                        }
                        .buttonStyle(.kitSecondary)
                    } else {
                        Button(String(localized: "Sso.continue", defaultValue: "Continue"), action: start)
                            .buttonStyle(.kitPrimary)
                            .disabled(!ready)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .signInButtonRow()
            }
        }
        .signInScreenChrome(String(localized: "SignIn.way.sso", defaultValue: "Sign in through your organisation"), backHidden: login.busy)
        .task {
            await login.refresh()
        }
        .onDisappear {
            login.cancel()
        }
        .sharedSheet(isPresented: webSheetBinding) {
            SsoWebSheet(login: login)
        }
        .sharedSheet(item: $profileTarget, onDismiss: finish) { target in
            ProfileSetupSheet(env: env, account: target.account, profile: target.profile)
        }
        .onChange(of: login.signedIn) { _, signedIn in
            guard let signedIn else { return }
            Task {
                await offerProfile(signedIn)
            }
        }
    }

    // MARK: The broker

    private var isOther: Bool {
        otherBroker ?? (login.brokerUrl != login.defaultBrokerUrl)
    }

    private var otherBinding: Binding<Bool> {
        Binding(
            get: { isOther },
            set: { other in
                problem = ""
                otherBroker = other
                if other {
                    brokerFocused = true
                } else {
                    // back to the build's address for good: the setting goes with the choice
                    brokerText = nil
                    login.setBrokerUrl("")
                }
            }
        )
    }

    private var typed: String {
        brokerText ?? (isOther ? login.brokerUrl : "")
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { typed },
            set: {
                brokerText = $0
                problem = ""
            }
        )
    }

    private var chosen: String {
        isOther ? SsoLogin.normalised(typed) : login.defaultBrokerUrl
    }

    private var typedAllowed: Bool {
        let value = SsoLogin.normalised(typed)
        return value.isEmpty || SsoLogin.isAllowedBroker(value)
    }

    private var ready: Bool {
        !login.busy && !chosen.isEmpty && SsoLogin.isAllowedBroker(chosen)
    }

    private var shownError: String? {
        if !problem.isEmpty { return problem }
        return login.busy ? nil : login.error
    }

    private func host(of url: String) -> String {
        URL(string: url)?.host ?? url
    }

    /// the choice wins over the setting as the sign-in starts; the build's own broker is stored as ""
    private func start() {
        brokerFocused = false
        let url = chosen
        guard !url.isEmpty, SsoLogin.isAllowedBroker(url) else {
            problem = String(
                localized: "SignIn.sso.notAllowed",
                defaultValue: "That broker address is not allowed: https, or plain http on this machine only."
            )
            return
        }
        problem = ""
        let setting = url == login.defaultBrokerUrl ? "" : url
        let current = login.brokerUrl == login.defaultBrokerUrl ? "" : login.brokerUrl
        if setting != current {
            login.setBrokerUrl(setting)
        }
        login.start()
    }

    private var webSheetBinding: Binding<Bool> {
        Binding(
            get: { login.stage == .browser && login.authorizeURL != nil },
            set: { presented in
                if !presented, login.stage == .browser {
                    login.cancel()
                }
            }
        )
    }

    // MARK: After the sign-in

    private func offerProfile(_ signedIn: SsoSignedIn) async {
        if await ProfileSetupSheet.isDue(env: env, account: signedIn.account) {
            profileTarget = signedIn
        } else {
            finish()
        }
    }

    private func finish() {
        guard !finished, let signedIn = login.signedIn else { return }
        finished = true
        onCompleted?(signedIn.account)
    }
}

extension SsoSignedIn: Identifiable {
    var id: String {
        account.rawValue
    }
}
