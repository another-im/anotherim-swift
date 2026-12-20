import CryptoKit
import Foundation
import Network

// MARK: - What the broker says

/// The picture the broker had for the person, as it came (base64 decoded).
struct SsoPhoto: Equatable, Sendable {
    let type: String
    let data: Data
}

/// What the broker said about the person, for the profile screen (D6):
/// `display_name`, `given_name`, `family_name` and, when the deployment has a
/// photo source, the photo. Kept from `signedIn` until the next `start()`.
struct SsoProfile: Equatable, Sendable {
    let displayName: String
    let givenName: String
    let familyName: String
    let photo: SsoPhoto?

    /// The broker's `display_name`, or the two name claims joined.
    var suggestedName: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return [givenName, familyName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static let empty = SsoProfile(displayName: "", givenName: "", familyName: "", photo: nil)
}

/// The broker's answer, once the account is stored: whose profile to offer.
struct SsoSignedIn: Equatable, Sendable {
    let account: BareJID
    let profile: SsoProfile
}

enum SsoStage: String, Equatable, Sendable {
    case idle
    case browser
    case exchanging
    case done
    case error
}

// MARK: - The flow

/// Signing in through the organisation's broker: `anotherim-desktop/backend/SsoLogin.cpp`
/// in Swift, against the contract in `anotherim-desktop/docs/sso-broker.md`.
///
/// The phone never speaks OpenID Connect to the identity provider: the
/// broker does that half and hands back an XMPP account. The shape is
/// RFC 8252's for native apps -- PKCE S256 and a redirect back to the app.
/// The page is shown in the app's own `WKWebView` (`SsoWebSheet`), so the
/// redirect is a loopback listener on 127.0.0.1 (the "embedded" path of the
/// contract): the sheet hands a navigation to the redirect URI to
/// `handleCallback` before it loads, and the listener answers anyway for a
/// browser that would reach it.
///
/// What comes back today is a JID and a password the broker set on the
/// account; from `signedIn` on it is an ordinary account
/// (`AppEnvironment.addAccount`). A credential of another type is refused
/// here rather than stored half.
@MainActor
final class SsoLogin: ObservableObject {
    /// A constant, so readable off the main actor (TokenRequest's default).
    nonisolated static let clientId = "another-im-qt"
    nonisolated static let brokerSettingKey = "sso_broker_url"
    /// The example deployment's broker, unless the build names another one
    /// (`SSO_BROKER_URL` in Info.plist, set through project.yml's
    /// `info.properties`).
    static let fallbackBroker = "https://sso.gosplan.ee"

    /// idle | browser | exchanging | done | error
    @Published private(set) var stage: SsoStage = .idle
    @Published private(set) var error: String?
    /// Where the broker lives: the `sso_broker_url` setting over the build's default.
    @Published private(set) var brokerUrl: String = SsoLogin.defaultBroker
    /// The page the sheet shows, once `start()` has one.
    @Published private(set) var authorizeURL: URL?
    /// Where the broker sends the page back, for the sheet to recognise it.
    @Published private(set) var redirectURL: URL?
    /// The account the broker handed over, stored and enabled.
    @Published private(set) var signedIn: SsoSignedIn?

    var busy: Bool {
        stage == .browser || stage == .exchanging
    }

    /// The build's default, so the custom-address field can say what it replaces.
    let defaultBrokerUrl = SsoLogin.defaultBroker

    private let env: AppEnvironment
    private var eventsTask: Task<Void, Never>?
    private var exchangeTask: Task<Void, Never>?
    private var loopback: SsoLoopbackListener?
    private var state = ""
    private var verifier = ""
    /// Bumped by every start/cancel so a late answer cannot move a newer run.
    private var run: UInt64 = 0

    init(env: AppEnvironment) {
        self.env = env
    }

    deinit {
        eventsTask?.cancel()
        exchangeTask?.cancel()
        loopback?.cancel()
    }

    // MARK: The broker

    /// Whether the build names a broker (`SSO_BROKER_URL`), as web's
    /// `edition.brokerNamed`: the sign-in menu offers the organisation's
    /// button only then, or once the setting names one, since the compiled-in
    /// fallback is the example rig's, which signs nobody in.
    static var buildNamesBroker: Bool {
        !normalised((Bundle.main.infoDictionary?["SSO_BROKER_URL"] as? String) ?? "").isEmpty
    }

    /// The address the build compiled in, without trailing slashes.
    static var defaultBroker: String {
        let fromBundle = (Bundle.main.infoDictionary?["SSO_BROKER_URL"] as? String) ?? ""
        let trimmed = normalised(fromBundle)
        return trimmed.isEmpty ? fallbackBroker : trimmed
    }

    /// A broker address as the setting holds it: trimmed, no trailing slashes.
    static func normalised(_ url: String) -> String {
        var value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    /// Whether `url` may be the broker: https, or plain http to this machine
    /// alone (127.x, localhost, ::1 -- what a rig's local mode serves on).
    /// The token exchange brings the new account's password back over this
    /// URL, so anything else in clear is refused.
    static func isAllowedBroker(_ url: String) -> Bool {
        guard let parsed = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parsed.scheme?.lowercased(),
              let rawHost = parsed.host, !rawHost.isEmpty
        else {
            return false
        }
        if scheme == "https" { return true }
        guard scheme == "http" else { return false }
        var host = rawHost.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host == "localhost" || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { Int($0) }.filter { (0...255).contains($0) }
        guard parts.count == 4, octets.count == 4 else {
            return false
        }
        return octets[0] == 127
    }

    /// Read the setting and follow `setting Changed` from then on.
    func refresh() async {
        startEventsIfNeeded()
        guard let api = try? env.api() else { return }
        if let value = try? await api.settingGet(Self.brokerSettingKey) {
            applyBroker(value)
        }
    }

    /// Refused, with `error` set and the setting untouched, unless
    /// `isAllowedBroker` says so. "" returns to the build's default.
    func setBrokerUrl(_ url: String) {
        let value = Self.normalised(url)
        if !value.isEmpty, !Self.isAllowedBroker(value) {
            setError(String(
                localized: "Sso.error.brokerNotHttps",
                defaultValue: "The SSO broker address must start with https:// - the sign-in would otherwise send your new account's password in clear."
            ))
            return
        }
        if let api = try? env.api() {
            Task {
                await api.settingSet(Self.brokerSettingKey, value: value)
            }
        }
        applyBroker(value)
    }

    private func startEventsIfNeeded() {
        guard eventsTask == nil, let runtime = try? env.xmppRuntime() else { return }
        eventsTask = Task { [weak self] in
            // The broker's setting alone: nothing else wakes the sign-in.
            let events = await runtime.events { event in
                if case .settingChanged(let key, _, _) = event.kind { return key == SsoLogin.brokerSettingKey }
                return false
            }
            for await event in events {
                guard !Task.isCancelled else { return }
                if case .settingChanged(let key, let value, _) = event.kind, key == SsoLogin.brokerSettingKey {
                    self?.applyBroker(value)
                }
            }
        }
    }

    // "" is not a value here: it means the default stands.
    private func applyBroker(_ url: String) {
        var next = Self.normalised(url)
        if next.isEmpty {
            next = Self.defaultBroker
        }
        if brokerUrl != next {
            brokerUrl = next
        }
    }

    // MARK: PKCE

    /// `bytes` random bytes as base64url without padding: 16 → 22 chars, 32 → 43.
    static func randomUrlSafe(bytes: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let raw = (0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return base64url(Data(raw))
    }

    /// RFC 7636 S256: base64url(SHA-256(verifier)).
    static func pkceChallenge(_ verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `GET <broker>/v1/authorize`, its parameters in the order `SsoLogin::start` adds them.
    static func authorizeURL(broker: String, redirectUri: String, state: String, challenge: String, locale: String) -> URL? {
        let pairs: [(String, String)] = [
            ("client_id", clientId),
            ("response_type", "code"),
            ("redirect_uri", redirectUri),
            ("state", state),
            ("code_challenge", challenge),
            ("code_challenge_method", "S256"),
            ("ui_locales", locale)
        ]
        let query = pairs.map { "\($0.0)=\(percentEncoded($0.1))" }.joined(separator: "&")
        return URL(string: "\(broker)/v1/authorize?\(query)")
    }

    /// The identity provider speaks et, en and ru; anything else falls back to en.
    static func uiLocale(_ locale: Locale = .current) -> String {
        let code = (locale.language.languageCode?.identifier ?? "en").lowercased()
        return (code == "et" || code == "ru") ? code : "en"
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func percentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    // MARK: Start, cancel, the redirect

    /// Open the loopback port, build the authorize URL and hand it to the
    /// sheet (`authorizeURL`, stage `browser`).
    func start() {
        if busy { return }
        setError(nil)
        signedIn = nil
        // A broker in force from an older setting was never seen by
        // setBrokerUrl, so it is checked here, before a port is opened.
        guard Self.isAllowedBroker(brokerUrl) else {
            fail(String(
                localized: "Sso.error.brokerPlainHttp",
                defaultValue: "The SSO broker \(brokerUrl) is not an https address; refusing to sign in over plain http."
            ))
            return
        }
        run &+= 1
        let thisRun = run
        state = Self.randomUrlSafe(bytes: 16)
        verifier = Self.randomUrlSafe(bytes: 32)
        closeLoopback()
        let listener = SsoLoopbackListener { [weak self] url in
            Task { @MainActor [weak self] in
                _ = self?.handleCallback(url)
            }
        }
        loopback = listener
        stage = .browser
        Task { [weak self] in
            do {
                let port = try await listener.start()
                guard let self, self.run == thisRun, self.stage == .browser else {
                    listener.cancel()
                    return
                }
                let redirect = "http://127.0.0.1:\(port)/callback"
                self.redirectURL = URL(string: redirect)
                self.authorizeURL = Self.authorizeURL(
                    broker: self.brokerUrl,
                    redirectUri: redirect,
                    state: self.state,
                    challenge: Self.pkceChallenge(self.verifier),
                    locale: Self.uiLocale()
                )
                if self.authorizeURL == nil {
                    self.fail(String(
                        localized: "Sso.error.badBrokerUrl",
                        defaultValue: "The SSO broker address \(self.brokerUrl) is not a valid URL."
                    ))
                }
            } catch {
                guard let self, self.run == thisRun else { return }
                self.fail(String(
                    localized: "Sso.error.loopback",
                    defaultValue: "Could not open a local port for the sign-in page to come back to."
                ))
            }
        }
    }

    func cancel() {
        run &+= 1
        exchangeTask?.cancel()
        exchangeTask = nil
        closeLoopback()
        state = ""
        verifier = ""
        authorizeURL = nil
        redirectURL = nil
        setError(nil)
        stage = .idle
    }

    /// The redirect back, from the sheet or the loopback listener. False
    /// when it is not ours (bad state, no code) -- and then nothing moves,
    /// so a stray hit on the listener cannot end a real sign-in.
    @discardableResult
    func handleCallback(_ url: URL) -> Bool {
        guard stage == .browser, !state.isEmpty else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String {
            items.first { $0.name == name }?.value ?? ""
        }
        guard item("state") == state else { return false }
        let error = item("error")
        if !error.isEmpty {
            let description = item("error_description")
            fail(description.isEmpty ? error : description)
            return true
        }
        let code = item("code")
        guard !code.isEmpty else { return false }
        closeLoopback()
        exchange(code)
        return true
    }
}

// MARK: The token

extension SsoLogin {
    private struct TokenRequest: Encodable {
        let grantType = "authorization_code"
        let clientId = SsoLogin.clientId
        let code: String
        let codeVerifier: String
        let redirectUri: String

        enum CodingKeys: String, CodingKey {
            case grantType = "grant_type"
            case clientId = "client_id"
            case code
            case codeVerifier = "code_verifier"
            case redirectUri = "redirect_uri"
        }
    }

    private struct TokenAnswer {
        let jid: String
        let type: String
        let secret: String
        let profile: SsoProfile
    }

    private func exchange(_ code: String) {
        // The one request that carries the password back; checked again so
        // no path to here can skip it.
        guard Self.isAllowedBroker(brokerUrl) else {
            fail(String(
                localized: "Sso.error.brokerPlainHttp",
                defaultValue: "The SSO broker \(brokerUrl) is not an https address; refusing to sign in over plain http."
            ))
            return
        }
        guard let redirectURL, let url = URL(string: "\(brokerUrl)/v1/token") else {
            fail(String(localized: "Sso.error.badBrokerUrl", defaultValue: "The SSO broker address \(brokerUrl) is not a valid URL."))
            return
        }
        stage = .exchanging
        let body = TokenRequest(code: code, codeVerifier: verifier, redirectUri: redirectURL.absoluteString)
        // Spent either way: a failed trade uses the code up, so a retry must
        // start over rather than send this one again.
        state = ""
        verifier = ""
        let thisRun = run
        let api: TackyAPI
        do {
            api = try env.api()
        } catch {
            fail(error.localizedDescription)
            return
        }
        // The backend makes the POST (`http request`: Tacky's client over
        // rustls, with the app's certificate answers -- a broker behind a
        // certificate the user pinned is reached, one they did not is asked
        // about as `setting CertificateUntrusted`); the app has no HTTP
        // client of its own. `SsoLogin::exchange` gives the broker 30 s.
        exchangeTask = Task { [weak self] in
            do {
                let json = try String(data: JSONEncoder().encode(body), encoding: .utf8) ?? ""
                let reply = try await api.httpRequest(
                    method: "POST",
                    url: url.absoluteString,
                    body: json,
                    contentType: "application/json",
                    headers: ["Accept": "application/json"],
                    timeoutMilliseconds: 30_000
                )
                guard !Task.isCancelled, let self, self.run == thisRun else { return }
                let answer = try Self.readToken(status: reply.status, data: Data(reply.body.utf8))
                await self.store(answer, run: thisRun)
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.run == thisRun, !Task.isCancelled else { return }
                self.fail(error.localizedDescription)
            }
        }
    }

    /// Read the broker's answer (`SsoLogin::onTokenReply`): a failure shows
    /// the broker's `error_description` verbatim, else what went wrong on
    /// the way; an answer without an account is refused.
    private static func readToken(status: Int, data: Data) throws -> TokenAnswer {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        func string(_ key: String, in dictionary: [String: Any]) -> String {
            dictionary[key] as? String ?? ""
        }
        guard (200..<300).contains(status) else {
            let description = string("error_description", in: object)
            let code = string("error", in: object)
            if !description.isEmpty { throw SsoError(description) }
            if !code.isEmpty { throw SsoError(code) }
            if status == 0 {
                throw SsoError(String(localized: "Sso.error.unreachable", defaultValue: "The sign-in service could not be reached."))
            }
            throw SsoError(String(localized: "Sso.error.status", defaultValue: "The sign-in service answered \(status)."))
        }
        let credential = object["credential"] as? [String: Any] ?? [:]
        let jid = string("jid", in: object)
        let type = string("type", in: credential)
        let secret = string("secret", in: credential)
        guard !jid.isEmpty, !type.isEmpty, !secret.isEmpty else {
            throw SsoError(String(localized: "Sso.error.noAccount", defaultValue: "The sign-in service answered without an account."))
        }
        var photo: SsoPhoto?
        if let photoObject = object["photo"] as? [String: Any] {
            let base64 = string("data", in: photoObject)
            if !base64.isEmpty, let bytes = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), !bytes.isEmpty {
                photo = SsoPhoto(type: string("type", in: photoObject), data: bytes)
            }
        }
        let profile = SsoProfile(
            displayName: string("display_name", in: object),
            givenName: string("given_name", in: object),
            familyName: string("family_name", in: object),
            photo: photo
        )
        return TokenAnswer(jid: jid, type: type, secret: secret, profile: profile)
    }

    /// The credential is the account's password (v1); anything else is
    /// refused rather than stored as one.
    private func store(_ answer: TokenAnswer, run thisRun: UInt64) async {
        guard answer.type == "password" else {
            fail(String(
                localized: "Sso.error.credentialType",
                defaultValue: "The sign-in service handed back a \"\(answer.type)\" credential, which this app cannot use yet. Only a password is accepted."
            ))
            return
        }
        do {
            let account = try BareJID(answer.jid)
            try await env.addAccount(account, password: answer.secret)
            guard run == thisRun else { return }
            exchangeTask = nil
            signedIn = SsoSignedIn(account: account, profile: answer.profile)
            stage = .done
        } catch {
            guard run == thisRun else { return }
            fail(error.localizedDescription)
        }
    }

    // MARK: Plumbing

    private func closeLoopback() {
        loopback?.cancel()
        loopback = nil
    }

    private func setError(_ message: String?) {
        if error != message {
            error = message
        }
    }

    private func fail(_ message: String) {
        closeLoopback()
        exchangeTask = nil
        setError(message)
        stage = .error
    }
}

/// A sign-in that failed, in the words the reader is shown.
struct SsoError: Error, LocalizedError, Equatable, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

// MARK: - The loopback listener

/// One HTTP request on 127.0.0.1, read to the end of its headers, answered
/// with a page that says to come back to the app, and closed
/// (`SsoLogin::onLoopbackConnection`). Every `GET` target is handed to
/// `onRequest` as `http://127.0.0.1<target>`; the sign-in decides whether it
/// is its callback. Embedded, the sheet intercepts the redirect before it
/// loads, so this page is read only by a browser that reached the port.
final class SsoLoopbackListener: @unchecked Sendable {
    private let queue = DispatchQueue(label: "im.another.sso-loopback")
    private let onRequest: @Sendable (URL) -> Void
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var buffers: [ObjectIdentifier: Data] = [:]
    private var startContinuation: CheckedContinuation<UInt16, any Error>?
    private var cancelled = false

    init(onRequest: @escaping @Sendable (URL) -> Void) {
        self.onRequest = onRequest
    }

    /// Bind 127.0.0.1 on a free port; answers the port once listening.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                if cancelled {
                    continuation.resume(throwing: SsoError("cancelled"))
                    return
                }
                let parameters = NWParameters.tcp
                parameters.allowLocalEndpointReuse = true
                parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
                let listener: NWListener
                do {
                    listener = try NWListener(using: parameters)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                self.listener = listener
                startContinuation = continuation
                listener.stateUpdateHandler = { [weak self] state in
                    self?.listenerStateChanged(state)
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                listener.start(queue: queue)
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            cancelled = true
            listener?.cancel()
            listener = nil
            for connection in connections.values {
                connection.cancel()
            }
            connections.removeAll()
            buffers.removeAll()
            if let continuation = startContinuation {
                startContinuation = nil
                continuation.resume(throwing: SsoError("cancelled"))
            }
        }
    }

    // On `queue`.
    private func listenerStateChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            if let continuation = startContinuation {
                startContinuation = nil
                if let port = listener?.port?.rawValue, port != 0 {
                    continuation.resume(returning: port)
                } else {
                    continuation.resume(throwing: SsoError("no port"))
                }
            }

        case .failed(let error):
            if let continuation = startContinuation {
                startContinuation = nil
                continuation.resume(throwing: error)
            }

        case .cancelled:
            if let continuation = startContinuation {
                startContinuation = nil
                continuation.resume(throwing: SsoError("cancelled"))
            }

        default:
            break
        }
    }

    // On `queue`.
    private func accept(_ connection: NWConnection) {
        guard !cancelled else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        buffers[id] = Data()
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.drop(id)
            } else if case .cancelled = state {
                self?.drop(id)
            }
        }
        connection.start(queue: queue)
        read(connection, id: id)
    }

    // On `queue`.
    private func read(_ connection: NWConnection, id: ObjectIdentifier) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content {
                buffers[id, default: Data()].append(content)
            }
            let buffer = buffers[id] ?? Data()
            let headersEnd = buffer.range(of: Data("\r\n\r\n".utf8))
            if headersEnd == nil, error == nil, !isComplete, buffer.count < 16384 {
                read(connection, id: id)
                return
            }
            if let requestLine = buffer.split(separator: UInt8(ascii: "\n"), maxSplits: 1, omittingEmptySubsequences: false).first {
                let line = (String(bytes: requestLine, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = line.split(separator: " ")
                if parts.count >= 2, parts[0] == "GET", let hit = URL(string: "http://127.0.0.1" + String(parts[1])) {
                    onRequest(hit)
                }
            }
            respond(connection, id: id)
        }
    }

    // On `queue`.
    private func respond(_ connection: NWConnection, id: ObjectIdentifier) {
        let text = String(localized: "Sso.loopback.page", defaultValue: "Signed in. You can close this page and return to the app.")
        let page = "<!doctype html><meta charset=utf-8><title>another.im</title>"
            + "<body style=\"font-family:sans-serif;background:#01355f;color:#eee;display:flex;"
            + "align-items:center;justify-content:center;height:100vh;margin:0\"><p>"
            + text.replacingOccurrences(of: "<", with: "&lt;") + "</p></body>"
        let body = Data(page.utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n"
        var response = Data(head.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            self?.drop(id)
        })
    }

    // On `queue`.
    private func drop(_ id: ObjectIdentifier) {
        connections[id] = nil
        buffers[id] = nil
    }
}
