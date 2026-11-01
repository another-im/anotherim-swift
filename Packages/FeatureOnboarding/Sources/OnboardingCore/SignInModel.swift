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
            self = .account("\(parts[0])@\(parts[1].lowercased())")
        } else if text.contains("."), Self.isServer(text) {
            self = .server(text.lowercased())
        } else if text.isEmpty || text.contains(where: { $0.isWhitespace || $0 == "/" }) {
            self = .invalid
        } else {
            self = .account("\(text)@\(provider)")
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
/// or by a device-link code. A sign-in is watched until it connects; one
/// that fails is taken away again and says why.
@MainActor
@Observable
public final class SignInModel {
    public enum Banner: Equatable, Sendable {
        case auth
        case connection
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
        await follow(jid, client.signIn(jid, password, server))
    }

    /// The account a registration just made, by its answers.
    public func signIn(jid: String, password: String, server: ServerChoice) async {
        await follow(jid, client.signIn(jid, password, server))
    }

    // MARK: OAuth

    /// Ask the provider for its page; a provider with none sends the person
    /// back to the password, which it shows.
    public func beginOAuth() async {
        guard !isBusy, case .account(let jid) = target else { return }
        banner = nil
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
        do {
            let added = try await client.oauthFinish(jid, url)
            oauth = .idle
            await follow(added, client.watch(added))
        } catch {
            oauth = .failed(error.localizedDescription)
        }
    }

    /// The page was closed: back to the menu.
    public func cancelOAuth() {
        oauth = .idle
    }

    // MARK: Device link

    /// The verdict for a pasted or scanned link; nil when it signed in.
    public func signIn(link: String) async -> String? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("xmpp:"), text.contains("?login") else {
            return "That is not a sign-in code or an invitation link."
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let jid = try await client.signInWithLink(text)
            await client.finish(jid)
            signedIn = jid
            return nil
        } catch {
            return "Could not sign in with the code: \(error.localizedDescription)"
        }
    }

    // MARK: Watching

    private func follow(_ jid: String, _ progress: AsyncStream<SignInProgress>) async {
        isBusy = true
        banner = nil
        liveState = nil
        defer {
            isBusy = false
            liveState = nil
        }
        for await step in progress {
            switch step {
            case .state(let word):
                liveState = word

            case .connected:
                await client.finish(jid)
                signedIn = jid
                return

            case .authFailed, .connectionFailed:
                banner = step == .authFailed ? .auth : .connection
                await client.remove(jid)
                return
            }
        }
    }
}
