import AnotherModels
import Foundation
import Observation

/// What the address field holds, read as anotherim-js's `addressTarget`.
public enum AddressTarget: Equatable, Sendable {
    /// A whole address.
    case account(String)
    /// Only a server's name: the person still has to add theirs.
    case server(String)
    case invalid

    /// With an @ it is an address (the domain lowercased); a name with a dot
    /// that is a valid server name is a server; anything else is a name at
    /// the provider.
    public init(_ input: String, provider: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("@") {
            let parts = text.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, Self.isAddress(text), Self.isServer(String(parts[1])) else {
                self = .invalid
                return
            }
            self = .account(text.lowercased())
        } else if text.contains("."), Self.isServer(text) {
            self = .server(text.lowercased())
        } else if text.isEmpty || text.contains(where: { $0.isWhitespace || $0 == "/" }) {
            self = .invalid
        } else {
            self = .account("\(text.lowercased())@\(provider)")
        }
    }

    /// `^[^@/\s]+@[^@/\s]+$`
    static func isAddress(_ text: String) -> Bool {
        text.range(of: #"^[^@/\s]+@[^@/\s]+$"#, options: .regularExpression) != nil
    }

    /// `^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$`, any case.
    public static func isServer(_ text: String) -> Bool {
        text.range(of: #"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Signing in to an existing account: by the provider's own page (OAuth)
/// first, by address and password where there is none or the person asks,
/// or by a device-link code. An account already on this device is refused
/// before anything is sent. A sign-in is watched until it connects; one that
/// fails or does not answer in time says why, and an account it added is
/// taken away again.
@MainActor
@Observable
public final class SignInModel {
    public enum Banner: Equatable, Sendable {
        case auth
        /// Not reached.
        case connection
        /// Reached, but no answer from it in time (#13).
        case notResponding
        /// The account is on this device already; `enabled` whether it is turned on.
        case exists(enabled: Bool)
        case other(String)
    }

    public enum OAuthStage: Equatable, Sendable {
        case idle
        case asking
        /// The page to open, and the redirect to wait for.
        case browser(URL)
        case finishing
        case failed(String)
    }

    /// The scheme the provider's page comes back to.
    public static let redirectScheme = "im.another.messenger"
    public static let redirect = "\(redirectScheme):/oauth"

    public var server = ServerChoice()
    public var address = ""
    public var password = ""
    /// The person chose address and password over the provider's page.
    public var passwordMode = false
    public private(set) var oauth = OAuthStage.idle
    /// Servers known to have no sign-in page of their own.
    public private(set) var noPage: Set<String> = []
    public private(set) var isBusy = false
    /// The connection's state word while a sign-in runs.
    public private(set) var liveState: String?
    public var banner: Banner?
    /// How long a sign-in waits for the connection's verdict.
    public var timeout: Duration = .seconds(45)
    /// The account that signed in; the screen goes once it is set.
    public private(set) var signedIn: String?

    private let client: OnboardingClient

    public init(client: OnboardingClient) {
        self.client = client
    }

    public var target: AddressTarget { AddressTarget(address, provider: server.domain) }

    public var showsPassword: Bool { passwordMode || noPage.contains(targetServer) }

    /// The domain the address is at, for the button and the notices.
    public var targetServer: String {
        switch target {
        case .account(let jid): String(jid.split(separator: "@").last ?? "")
        case .server(let name): name
        case .invalid: server.domain
        }
    }

    public var canSignIn: Bool {
        guard !isBusy, case .account = target else { return false }
        return showsPassword ? !password.isEmpty : true
    }

    /// Why the address will not do, once it is not empty.
    public enum AddressProblem: Equatable, Sendable {
        case needsName(server: String)
        case notAnAddress(server: String)
    }

    public var addressProblem: AddressProblem? {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        switch target {
        case .account: return nil
        case .server(let name): return .needsName(server: name)
        case .invalid: return .notAnAddress(server: server.domain)
        }
    }

    // MARK: Password

    public func signInWithPassword() async {
        guard canSignIn, case .account(let jid) = target else { return }
        await signIn(jid: jid, password: password, server: server)
    }

    /// The account a registration just made, by its answers.
    public func signIn(jid: String, password: String, server: ServerChoice) async {
        guard await accounts(refusing: jid) != nil else { return }
        await follow(jid, client.signIn(jid, password, server), created: true)
    }

    // MARK: OAuth

    /// Ask the provider for its page; a provider with none sends the person
    /// back to the password, which it shows.
    public func beginOAuth() async {
        guard !isBusy, case .account(let jid) = target else { return }
        banner = nil
        guard await accounts(refusing: jid) != nil else { return }
        oauth = .asking
        do {
            oauth = .browser(try await client.oauthBegin(jid, Self.redirect))
        } catch {
            let text = error.localizedDescription
            if text.range(of: "OAUTHBEARER|X-OAUTH2|registers no clients|metadata|page was not found", options: [.regularExpression, .caseInsensitive]) != nil {
                noPage.insert(targetServer)
                oauth = .idle
            } else {
                oauth = .failed(text)
            }
        }
    }

    /// The page came back.
    public func finishOAuth(_ url: URL) async {
        guard case .account(let jid) = target else { return }
        oauth = .finishing
        guard let before = await accounts(refusing: jid) else {
            oauth = .idle
            return
        }
        do {
            let added = try await client.oauthFinish(jid, url)
            oauth = .idle
            await follow(added, client.watch(added), created: !before.contains(added.lowercased()))
        } catch {
            oauth = .failed(error.localizedDescription)
        }
    }

    /// The page was closed: back to the menu.
    public func cancelOAuth() {
        oauth = .idle
    }

    // MARK: Device link

    /// The verdict on a pasted or scanned link itself, or the backend's
    /// refusal of it; how the sign-in went after that, the banner says.
    public func signIn(link: String) async -> String? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("xmpp:"), text.contains("?login") else {
            return "That is not a sign-in code or an invitation link."
        }
        banner = nil
        isBusy = true
        defer { isBusy = false }
        // The backend writes the link's token over an account already here,
        // and one that then failed was removed with its history and keys.
        guard let before = await accounts(refusing: Self.account(inLink: text)) else { return nil }
        let jid: String
        do {
            jid = try await client.signInWithLink(text)
        } catch {
            return "Could not sign in with the code: \(error.localizedDescription)"
        }
        await follow(jid, client.watch(jid), created: !before.contains(jid.lowercased()))
        return nil
    }

    /// The account an `xmpp:…?login` link names (the address part of
    /// account.tcl's `LoginUri parse`), lowercased, or nil when it names none
    /// this can read.
    static func account(inLink uri: String) -> String? {
        var rest = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = rest.firstIndex(of: "#") {
            rest = String(rest[..<hash])
        }
        guard rest.lowercased().hasPrefix("xmpp:") else { return nil }
        rest = String(rest.dropFirst(5))
        if rest.hasPrefix("//") {
            let path = rest.dropFirst(2)
            guard let slash = path.firstIndex(of: "/") else { return nil }
            rest = String(path[path.index(after: slash)...])
        }
        let address = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let bare = address.removingPercentEncoding?.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return AddressTarget.isAddress(bare) ? bare.lowercased() : nil
    }

    // MARK: Watching

    /// The accounts already on this device, lowercased; nil when `jid` is one
    /// of them or they could not be read, as the banner then says: a sign-in
    /// never touches an account it did not add.
    private func accounts(refusing jid: String?) async -> Set<String>? {
        do {
            let accounts = try await client.accounts()
            if let jid, let found = accounts.first(where: { $0.jid.lowercased() == jid.lowercased() }) {
                banner = .exists(enabled: found.connection != .disabled)
                return nil
            }
            return Set(accounts.map { $0.jid.lowercased() })
        } catch {
            banner = .other(error.localizedDescription)
            return nil
        }
    }

    /// Wait for the connection's verdict, `timeout` at most; a failed
    /// account is removed only when this sign-in added it.
    private func follow(_ jid: String, _ progress: AsyncStream<SignInProgress>, created: Bool) async {
        isBusy = true
        banner = nil
        liveState = nil
        defer {
            isBusy = false
            liveState = nil
        }
        let watching = Task { @MainActor [weak self] () -> SignInProgress in
            for await step in progress {
                guard case .state(let word) = step else { return step }
                self?.liveState = word
            }
            return .connectionFailed
        }
        let timer = Task { [timeout] () -> Bool in
            guard (try? await Task.sleep(for: timeout)) != nil else { return false }
            watching.cancel()
            return true
        }
        var verdict = await withTaskCancellationHandler { await watching.value } onCancel: { watching.cancel() }
        timer.cancel()
        // No verdict in our own time: the server says nothing.
        if await timer.value { verdict = .notResponding }
        if verdict == .connected {
            await client.finish(jid)
            signedIn = jid
            return
        }
        banner = switch verdict {
        case .authFailed: .auth
        case .notResponding: .notResponding
        default: .connection
        }
        if created {
            await client.remove(jid)
        }
    }
}
