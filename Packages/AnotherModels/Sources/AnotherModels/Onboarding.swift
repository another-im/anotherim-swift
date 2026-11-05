import AnotherFormat
import Foundation

/// The server an address lives on, and how to reach it when its name alone
/// does not say (anotherim-js's provider screen).
public struct ServerChoice: Equatable, Sendable {
    public static let `default` = "another.im"

    public var domain: String
    public var host: String
    /// Nil: the standard port.
    public var port: Int?
    /// TLS from the first byte instead of STARTTLS.
    public var directTLS: Bool
    /// Outranks the host.
    public var websocketURL: String

    public init(domain: String = ServerChoice.default, host: String = "", port: Int? = nil, directTLS: Bool = false, websocketURL: String = "") {
        (self.domain, self.host, self.port, self.directTLS, self.websocketURL) = (domain, host, port, directTLS, websocketURL)
    }

    public var hasAdvanced: Bool { !host.isEmpty || port != nil || directTLS || !websocketURL.isEmpty }
}

/// How a sign-in is going, as the backend's connection says it.
public enum SignInProgress: Equatable, Sendable {
    /// The wire's ConnState: connecting, authenticating, binding, waiting, offline…
    case state(String)
    case connected
    /// The server refused the address or the password.
    case authFailed
    /// The server could not be reached (a certificate refused counts here).
    case connectionFailed
    /// The server took the connection but did not answer in time.
    case notResponding
}

/// What a registration session says, by its token.
public enum RegistrationEvent: Equatable, Sendable {
    /// The form is ready to fetch; `challenges` the server offers (`captcha`, `pow`), `challenge` the one in force.
    case form(challenges: [String], challenge: String)
    /// A CAPTCHA picture is ready for this field.
    case media(variable: String)
    case success
    case failure(String)
}

/// Signing in and signing up, as the onboarding needs them.
public struct OnboardingClient: Sendable {
    /// The accounts on this device; a turned-off one's connection is `.disabled`.
    public var accounts: @MainActor @Sendable () async throws -> [Account]
    /// Turn a turned-off account on again.
    public var enable: @MainActor @Sendable (_ jid: String) async throws -> Void
    /// Add and enable the account, then follow its connection. The stream
    /// ends on `.connected` or a failure; the caller removes a failed one it created.
    public var signIn: @MainActor @Sendable (_ jid: String, _ password: String, _ server: ServerChoice) -> AsyncStream<SignInProgress>
    /// The account's connection, for one OAuth or a link already added and enabled.
    public var watch: @MainActor @Sendable (_ jid: String) -> AsyncStream<SignInProgress>
    /// Take a failed sign-in's account away again, history and keys and all:
    /// only for an account the sign-in itself added.
    public var remove: @MainActor @Sendable (_ jid: String) async -> Void
    /// The account is signed in: the app may show it.
    public var finish: @MainActor @Sendable (_ jid: String) async -> Void
    /// The provider's sign-in page for this address; `redirect` the URL it comes back to.
    public var oauthBegin: @MainActor @Sendable (_ jid: String, _ redirect: String) async throws -> URL
    /// The page came back to `url`: the account is added and enabled; answers its address.
    public var oauthFinish: @MainActor @Sendable (_ jid: String, _ url: URL) async throws -> String
    /// Add and enable the account a device-link code (`xmpp:…?login`) names; answers the address.
    public var signInWithLink: @MainActor @Sendable (_ uri: String) async throws -> String
    public var registerStart: @MainActor @Sendable (_ token: String, _ server: ServerChoice) async -> Void
    public var registerEvents: @MainActor @Sendable (_ token: String) -> AsyncStream<RegistrationEvent>
    public var registerForm: @MainActor @Sendable (_ token: String) async throws -> DataForm
    public var registerMedia: @MainActor @Sendable (_ token: String, _ variable: String) async throws -> Data
    /// Every field but the fixed ones; a list for a multi field.
    public var registerSubmit: @MainActor @Sendable (_ token: String, _ values: [String: [String]]) async -> Void
    public var registerChallenge: @MainActor @Sendable (_ token: String, _ challenge: String) async -> Void
    public var registerCancel: @MainActor @Sendable (_ token: String) async -> Void
    /// "another.im 1.0.2" for the welcome's foot.
    public var version: @MainActor @Sendable () -> String

    public init(
        accounts: @escaping @MainActor @Sendable () async throws -> [Account],
        enable: @escaping @MainActor @Sendable (String) async throws -> Void,
        signIn: @escaping @MainActor @Sendable (String, String, ServerChoice) -> AsyncStream<SignInProgress>,
        watch: @escaping @MainActor @Sendable (String) -> AsyncStream<SignInProgress>,
        remove: @escaping @MainActor @Sendable (String) async -> Void,
        finish: @escaping @MainActor @Sendable (String) async -> Void,
        oauthBegin: @escaping @MainActor @Sendable (String, String) async throws -> URL,
        oauthFinish: @escaping @MainActor @Sendable (String, URL) async throws -> String,
        signInWithLink: @escaping @MainActor @Sendable (String) async throws -> String,
        registerStart: @escaping @MainActor @Sendable (String, ServerChoice) async -> Void,
        registerEvents: @escaping @MainActor @Sendable (String) -> AsyncStream<RegistrationEvent>,
        registerForm: @escaping @MainActor @Sendable (String) async throws -> DataForm,
        registerMedia: @escaping @MainActor @Sendable (String, String) async throws -> Data,
        registerSubmit: @escaping @MainActor @Sendable (String, [String: [String]]) async -> Void,
        registerChallenge: @escaping @MainActor @Sendable (String, String) async -> Void,
        registerCancel: @escaping @MainActor @Sendable (String) async -> Void,
        version: @escaping @MainActor @Sendable () -> String
    ) {
        self.accounts = accounts
        self.enable = enable
        self.signIn = signIn
        self.watch = watch
        self.remove = remove
        self.finish = finish
        self.oauthBegin = oauthBegin
        self.oauthFinish = oauthFinish
        self.signInWithLink = signInWithLink
        self.registerStart = registerStart
        self.registerEvents = registerEvents
        self.registerForm = registerForm
        self.registerMedia = registerMedia
        self.registerSubmit = registerSubmit
        self.registerChallenge = registerChallenge
        self.registerCancel = registerCancel
        self.version = version
    }
}
