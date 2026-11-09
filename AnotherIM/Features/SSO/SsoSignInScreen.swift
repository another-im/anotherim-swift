import SwiftUI

/// "Sign in through your organisation", a screen of the sign-in (web's
/// `views/signin-card.ts`, `#ssoScreen`), offered only where a broker is
/// configured: the broker chosen (the build's, or another typed), Continue
/// starts `SsoLogin` and the broker's page comes up (`SsoWebSheet`); after
/// the account is stored, the profile sheet follows once per account (D6),
/// then `onCompleted` hears of the account. On the welcome the root state
/// has moved to main by itself.
struct SsoSignInScreen: View {
    @StateObject private var login: SsoLogin

    private let env: AppEnvironment
    private let onCompleted: ((BareJID) -> Void)?

    /// "Another broker…" once touched; until then it follows the setting.
    @State private var otherBroker: Bool?
    /// The address typed, once anything was; until then the setting's.
    @State private var brokerText: String?
    /// The broker address refused on Continue.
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
        Form {
            Section {
                Picker(String(localized: "SignIn.sso.broker", defaultValue: "Sign-in broker"), selection: otherBinding) {
                    Text(verbatim: host(of: login.defaultBrokerUrl)).tag(false)
                    Text(String(localized: "SignIn.sso.another", defaultValue: "Another broker…")).tag(true)
                }
                .disabled(login.busy)
                if isOther {
                    TextField(text: textBinding, prompt: Text(verbatim: login.defaultBrokerUrl)) {
                        Text(String(localized: "SignIn.sso.address", defaultValue: "Broker address"))
                    }
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($brokerFocused)
                    .disabled(login.busy)
                }
            } footer: {
                if isOther {
                    Text(String(
                        localized: "SignIn.sso.addressHint",
                        defaultValue: "The server that signs you in and hands out the account: https, or plain http on this machine only."
                    ))
                    .foregroundStyle(typedAllowed ? Color.secondary : Color.red)
                }
            }

            Section {
                Text(String(localized: "SignIn.sso.hint", defaultValue: "The broker signs you in on its own page and hands the account back here."))
                    .foregroundStyle(.secondary)
                if login.stage == .browser {
                    Text(String(localized: "SignIn.sso.browser", defaultValue: "Finish signing in in your browser, then come back here."))
                } else if login.stage == .exchanging {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(String(localized: "SignIn.sso.exchanging", defaultValue: "Setting up your account…"))
                    }
                }
                if let error = shownError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
            .font(.subheadline)

            Section {
                if login.busy {
                    Button(role: .cancel) {
                        login.cancel()
                    } label: {
                        Text(.globalCancel)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button(action: start) {
                        Text(String(localized: "Sso.continue", defaultValue: "Continue"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ready)
                }
            }
            .controlSize(.large)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        .navigationTitle(String(localized: "SignIn.way.sso", defaultValue: "Sign in through your organisation"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(login.busy)
        .scrollDismissesKeyboard(.interactively)
        .task {
            await login.refresh()
        }
        .onDisappear {
            login.cancel()
        }
        .sheet(isPresented: webSheetBinding) {
            SsoWebSheet(login: login)
        }
        .sheet(item: $profileTarget, onDismiss: finish) { target in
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

    /// Whether "Another broker…" is chosen: as touched, else as the setting stands.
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
                    // Back to the build's address, for good: the setting
                    // goes with the choice.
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

    /// The broker Continue would start with: the build's, or the one chosen.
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

    /// The broker's host, as the chooser names it.
    private func host(of url: String) -> String {
        URL(string: url)?.host ?? url
    }

    /// The choice wins over the setting the moment the sign-in starts; the
    /// build's own broker is stored as "", so it never sticks as a setting.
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
