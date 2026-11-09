import Combine
import Foundation
import SwiftUI

/// The sign-in card of anotherim-js (`views/signin-card.ts`), less its
/// drawing: the provider and the connection set by hand (the provider
/// screen), the address, and the ways in it leads to. *Continue on
/// <provider>* is OAuth on the provider's own page (`OAuthSignIn`); a
/// provider that has no page of its own, or *Use address and password*,
/// gets the password field in its place, sent over the backend as `account
/// add` + `enable` with a wait for the first verdict (`AppEnvironment.login`,
/// the account removed again on a failure, so the same form corrects it).
/// The QR code, the restore, the broker and the sign-up are screens of their
/// own that take the provider from here.
///
/// One per card: the welcome's (`SignInContext.welcome`) or the add-account
/// sheet's. The card owns no accounts; `signedIn` says which one connected.
@MainActor
final class SignInModel: ObservableObject {
    let context: SignInContext

    // MARK: The provider

    /// A server typed rather than the default.
    @Published var otherServer = false
    @Published var serverText = ""
    /// The connection by hand, under Advanced settings: all optional.
    @Published var serverHost = ""
    @Published var serverPort = ""
    @Published var directTLS = false
    @Published var websocketURL = ""
    @Published var showsAdvanced = false

    // MARK: The menu

    /// An address, a name at the provider, or a server.
    @Published var address = "" {
        didSet {
            addressProblem = ""
            error = ""
        }
    }

    @Published var password = "" {
        didSet { error = "" }
    }

    /// The password field instead of Continue: asked for, or the provider
    /// has no sign-in page.
    @Published var passwordMode = false
    /// Why the password field came up in place of Continue.
    @Published private(set) var notice = ""
    /// What is wrong with the address, once it was sent.
    @Published private(set) var addressProblem = ""
    /// Why the last password sign-in failed, in the backend's words.
    @Published private(set) var error = ""
    /// A password sign-in is being waited for.
    @Published private(set) var signingIn = false
    /// The account that connected, by any way in this card started.
    @Published private(set) var signedIn: BareJID?
    /// Whether there is a broker to offer: the build's, or the setting's.
    @Published private(set) var brokerConfigured: Bool

    let oauth: OAuthSignIn
    private let env: AppEnvironment
    private let backup: Bool
    /// Servers whose `oauth_begin` said they have no page of their own.
    private var noPage: Set<String> = []
    private var watch: Set<AnyCancellable> = []
    private var task: Task<Void, Never>?
    private var attempt = 0

    /// `backup` false where the store has accounts already (the welcome of
    /// an install whose accounts are all off): a restore wants an empty one.
    init(
        env: AppEnvironment,
        context: SignInContext,
        backup: Bool = true,
        oauthHost: OAuthSignIn.Host? = nil,
        brokerConfigured: Bool = SsoLogin.buildNamesBroker
    ) {
        self.env = env
        self.context = context
        self.backup = backup
        self.brokerConfigured = brokerConfigured
        oauth = OAuthSignIn(host: oauthHost ?? .live(env))
        oauth.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &watch)
        oauth.onStage = { [weak self] stage in self?.oauthMoved(stage) }
    }

    deinit {
        task?.cancel()
    }

    /// Read what the menu depends on beyond the build: a broker the setting
    /// names (web's `SsoLogin.configured`).
    func activate() async {
        guard !brokerConfigured, let api = try? env.api() else { return }
        let broker = (try? await api.settingGet(SsoLogin.brokerSettingKey)) ?? ""
        if !SsoLogin.normalised(broker).isEmpty {
            brokerConfigured = true
        }
    }

    // MARK: What is drawn

    /// The ways in, in order (`SignInMethods`).
    var methods: [SignInMethod] {
        SignInMethods.methods(SignInMethods.Input(
            brokerConfigured: brokerConfigured,
            backup: backup,
            closable: context.closable
        ))
    }

    /// The buttons after "or".
    var otherWays: [SignInMethod] {
        SignInMethods.otherWays(methods, intro: context.intro)
    }

    /// The server the provider screen names: the default, or the one typed.
    var chosenServer: String {
        otherServer ? serverText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : SignInMethods.defaultServer
    }

    /// The provider an address without a server is at.
    var provider: String {
        chosenServer.isEmpty ? SignInMethods.defaultServer : chosenServer
    }

    var target: AddressTarget {
        AddressTarget(address, provider: provider)
    }

    /// The password field instead of Continue: asked for, or the server the
    /// address names (which may not be the provider) has no page of its own.
    var withPassword: Bool {
        passwordMode || noPage.contains(target.domain ?? provider)
    }

    /// The OAuth screen is up: from Continue until it is closed, refused for
    /// want of a page (the menu then, with the password), or done.
    var showsOAuth: Bool {
        switch oauth.stage {
        case .asking, .browser, .finishing, .done, .error: true
        case .idle, .unsupported: false
        }
    }

    var busy: Bool {
        signingIn || oauth.isBusy
    }

    var canContinue: Bool {
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !busy
    }

    var canSignIn: Bool {
        guard case .account = target else { return false }
        return !password.isEmpty && !busy && endpointProblem == nil
    }

    // MARK: The provider screen

    /// Another server is taken only once its name is one.
    var providerValid: Bool {
        !otherServer || SignInMethods.validServer(serverText)
    }

    /// A host or WebSocket typed with no server's name: the name is still
    /// the part of the address after @, and is asked for (web's `nameNeeded`).
    var nameNeeded: Bool {
        otherServer && serverText.trimmingCharacters(in: .whitespaces).isEmpty
            && !(serverHost.trimmingCharacters(in: .whitespaces).isEmpty && websocketURL.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The provider screen's button: never another.im in place of a server
    /// typed (a host below is not the server's name).
    var useProviderTitle: String {
        if !otherServer || providerValid {
            return String(localized: "SignIn.provider.use", defaultValue: "Use \(provider)")
        }
        return String(localized: "SignIn.provider.useThis", defaultValue: "Use this provider")
    }

    /// The connection by hand, for the password sign-in and the sign-up.
    var endpoint: AccountEndpoint {
        AccountEndpoint(
            host: serverHost.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(serverPort.trimmingCharacters(in: .whitespacesAndNewlines)),
            directTLS: directTLS,
            websocketURL: websocketURL.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// What is wrong with the connection by hand: a port out of range or a
    /// WebSocket URL that is not one.
    var endpointProblem: String? {
        let port = serverPort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !port.isEmpty, Int(port).map({ (1 ... 65_535).contains($0) }) != true {
            return String(localized: "SignIn.provider.badPort", defaultValue: "A port is a number from 1 to 65535.")
        }
        return Self.websocketURLError(for: websocketURL)
    }

    /// The connection screen opens with its fields shown when any is set.
    func openingProvider() {
        showsAdvanced = !(serverHost.isEmpty && serverPort.isEmpty && !directTLS && websocketURL.isEmpty)
    }

    // MARK: Actions

    /// *Continue on <provider>*: the provider's page for the address.
    func continueOnProvider() {
        switch target {
        case .account(let jid):
            addressProblem = ""
            notice = ""
            Task { await oauth.start(jid) }

        case .server(let domain):
            // oauth_begin takes an account, so a server alone wants the name.
            addressProblem = String(localized: "SignIn.address.addName", defaultValue: "Add your name to the address: name@\(domain).")

        case .none:
            addressProblem = String(localized: "SignIn.address.notAnAddress", defaultValue: "That is not an address. It looks like name@\(provider).")
        }
    }

    /// The password sign-in, with the connection the provider screen set.
    func signInWithPassword() {
        guard !busy else { return }
        guard case .account(let jid) = target else {
            continueOnProvider()
            return
        }
        guard !password.isEmpty, endpointProblem == nil else { return }
        error = ""
        signingIn = true
        attempt += 1
        let current = attempt
        let password = password
        let endpoint = endpoint
        task = Task { [weak self, env] in
            do {
                try await env.login(jid, password: password, endpoint: endpoint)
                guard let self, self.attempt == current else { return }
                self.signingIn = false
                self.signedIn = jid
            } catch {
                guard let self, self.attempt == current else { return }
                self.signingIn = false
                self.error = Self.message(for: error)
            }
        }
    }

    /// From the OAuth screen: the password for this sign-in instead.
    func usePassword() {
        oauth.cancel()
        passwordMode = true
    }

    /// Back from the OAuth screen: the menu again.
    func cancelOAuth() {
        oauth.cancel()
    }

    func retryOAuth() {
        guard let account = oauth.account else { return }
        Task { await oauth.start(account) }
    }

    /// The card goes: nothing it started goes on waiting for it.
    func stop() {
        attempt += 1
        task?.cancel()
        signingIn = false
        if oauth.isBusy {
            oauth.cancel()
        }
    }

    private func oauthMoved(_ stage: OAuthSignIn.Stage) {
        switch stage {
        case .unsupported:
            // A provider with no sign-in page of its own: back to the menu,
            // with the password field.
            let domain = oauth.account?.domain ?? provider
            noPage.insert(domain)
            notice = String(localized: "SignIn.oauth.noPage", defaultValue: "\(domain) has no sign-in page of its own. Sign in with your password.")

        case .done(let jid):
            signedIn = jid

        default:
            break
        }
    }

    // MARK: Words

    /// The backend's text, except for a bad password, where the app's own
    /// wording is kept.
    static func message(for error: any Error) -> String {
        if let error = error as? AccountManagementError {
            return error.localizedDescription
        }
        let xmppError = XMPPError.from(error)
        switch xmppError.kind {
        case .authenticationFailed:
            return String(localized: .loginErrorInvalidCredentials)

        case .alreadyExists:
            return String(localized: .settingsAccountsErrorAlreadyExists)

        case .timeout:
            return String(localized: .loginErrorServerUnavailable)

        default:
            return xmppError.message.isEmpty ? String(localized: .loginErrorUnknown) : xmppError.message
        }
    }

    /// A WebSocket URL, when given, must be `ws://` or `wss://` with a host;
    /// empty is fine (the backend resolves the server). Shared by the
    /// sign-up and the account page.
    static func websocketURLError(for text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard
            let url = URL(string: value),
            let scheme = url.scheme?.lowercased(),
            scheme == "ws" || scheme == "wss",
            url.host != nil
        else {
            return String(localized: "Login.Error.invalidWebsocketUrl", defaultValue: "Enter a ws:// or wss:// address")
        }
        return nil
    }
}
