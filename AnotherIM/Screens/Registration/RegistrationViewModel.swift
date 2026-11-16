import Foundation
import SwiftUI
import UIKit

// MARK: - Enums
/// `RegistrationController::State` by name, as the JS `state/registration.ts`.
enum RegistrationPhase: Equatable {
    case idle
    case connecting
    case ready
    case submitting
    case completed(BareJID)
    case error(String)
}

// MARK: - Model
/// One in-band sign-up (XEP-0077), the iOS twin of `RegistrationController`
/// and of anotherim-web's `state/registration.ts` (porting guide A4).
///
/// Everything is keyed by a token this client picks. `register connect`
/// opens a throwaway session with the server and answers with an event:
/// `Form`, after which the form is fetched, then a `MediaReady` per CAPTCHA.
/// The verdict on a submit is `Success` or `Error`, also an event. The
/// session holds a connection open in the backend until it is cancelled, so
/// `cancel` goes whenever the screen goes away.
///
/// Registering does not add the account: on `Success` the JID is the
/// `username` answer (with the host added when it has no `@`) and it signs
/// in as any account does (`AppEnvironment.login`): added, enabled, and
/// waited for until it is connected, or removed again with the reason.
///
/// A server may ask for a proof of work, a picture to read, or both
/// (ejabberd's `captcha_pow` beside `captcha_cmd`). The backend answers the
/// proof itself and, where both are offered, the proof by default: `Form`
/// names the challenges offered and the one answered, and `usePicture`
/// switches (`register set_challenge`, then a new `Form`).
@MainActor
final class RegistrationViewModel: ObservableObject {
    @Published var selectedServer: RegistrationServer?
    @Published var customServer = ""
    @Published var customServerError: String?
    /// The WebSocket endpoint, under "Advanced"; kept by the new account.
    @Published var websocketURL = ""
    /// The host, port and TLS mode the sign-in's provider screen named
    /// (`ask`); the sign-up dials by them and the new account keeps them.
    private(set) var dialHost = ""
    private(set) var dialPort: Int?
    private(set) var directTLS = false
    @Published var showsAdvanced = false
    @Published private(set) var phase: RegistrationPhase = .idle
    /// The server's questions, once they came; hidden fields are kept and never drawn.
    @Published private(set) var form: DataForm?
    /// What was typed, by field var; kept across a retry so the fresh form gets it back.
    @Published var values: [String: [String]] = [:]
    /// CAPTCHA pictures by field var.
    @Published private(set) var media: [String: UIImage] = [:]
    @Published var confirmPassword = ""
    /// `Form`'s word: the XEP-0158 challenges offered (`pow`, `captcha`) and the one answered.
    @Published private(set) var challenges: [String] = []
    @Published private(set) var challenge = ""

    let availableServers: [RegistrationServer] = [.anotherIM, .conversationsIM, .manual]
    /// Unique per sign-up: `another-ios-<random>-<n>`.
    let token: String

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?
    /// Done once the runtime has this model as a subscriber: `register
    /// connect` waits for it, or a quick `Form` could come before anyone listens.
    private var subscribed: Task<Void, Never>?
    /// The picture chosen over the proof of work, asked again on a retry.
    private var wantsPicture = false
    private var formAsked: UInt64 = 0
    private var host = ""
    private var started = false
    /// A submit the server refused has spent the form's XEP-0158 challenge:
    /// ejabberd checks the proof of work (or the CAPTCHA) first and deletes
    /// the challenge whatever the verdict, so the same form submitted again
    /// is "The CAPTCHA verification has failed". The next submit needs a
    /// fresh form (`retry`).
    private var formSpent = false

    private static var tokenSequence: UInt64 = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        selectedServer = .anotherIM
        Self.tokenSequence &+= 1
        let random = String(UInt64.random(in: 0 ... UInt64.max), radix: 36)
        token = "another-ios-\(random)-\(Self.tokenSequence)"
    }

    deinit {
        subscribed?.cancel()
        eventsTask?.cancel()
    }

    var isManualServer: Bool {
        selectedServer == .manual
    }

    var isLoading: Bool {
        phase == .connecting || phase == .submitting
    }

    /// The server chosen, as the host `register connect` gets.
    var serverHost: String {
        isManualServer
            ? customServer.trimmingCharacters(in: .whitespacesAndNewlines)
            : selectedServer?.domain ?? ""
    }

    /// Step one: a server to ask.
    var canConnect: Bool {
        !serverHost.isEmpty && (!isManualServer || customServerError == nil) && websocketURLError == nil && !isLoading
    }

    var websocketURLError: String? {
        SignInModel.websocketURLError(for: websocketURL)
    }

    /// The fields to draw: everything but `hidden`, in the server's order.
    var visibleFields: [DataFormField] {
        (form?.fields ?? []).filter { !$0.isHidden }
    }

    var hasPasswordField: Bool {
        visibleFields.contains { $0.variable == "password" && $0.isPassword }
    }

    var confirmPasswordError: String? {
        guard hasPasswordField, !confirmPassword.isEmpty else { return nil }
        return confirmPassword == value(for: "password") ? nil : String(localized: .registrationConfirmPasswordError)
    }

    /// Step two: every required answer given, the password repeated.
    var isInputValid: Bool {
        guard form != nil, phase == .ready else { return false }
        for field in visibleFields where field.required && field.type != "fixed" {
            if (values[field.variable] ?? []).allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                return false
            }
        }
        if hasPasswordField {
            guard !value(for: "password").isEmpty, confirmPassword == value(for: "password") else { return false }
        }
        return true
    }

    func value(for variable: String) -> String {
        values[variable]?.first ?? ""
    }

    /// The var of the CAPTCHA field, when the form has one: the one with a
    /// picture, else one named like a CAPTCHA.
    var captchaVariable: String? {
        if let withMedia = visibleFields.first(where: { !$0.mediaCID.isEmpty || media[$0.variable] != nil }) {
            return withMedia.variable
        }
        return visibleFields.first {
            let name = $0.variable.lowercased()
            return name.contains("captcha") || name.contains("ocr")
        }?.variable
    }

    /// The vars of the fields that carry a picture (XEP-0221 media): their
    /// answers belong to the CAPTCHA they were read from.
    var mediaVariables: Set<String> {
        var out = Set(media.keys)
        guard let form else { return out }
        for (field, raw) in zip(form.fields, form.raw["fields"].arrayValue)
            where !field.mediaCID.isEmpty || raw["media"] != .null {
            out.insert(field.variable)
        }
        return out
    }

    /// The form offers both a proof of work and a picture, so the person may choose.
    var canChooseChallenge: Bool {
        challenges.contains("pow") && challenges.contains("captcha") && phase == .ready
    }

    var usesPicture: Bool {
        challenge == "captcha"
    }
}

// MARK: - Actions
extension RegistrationViewModel {
    /// Ask the chosen server what it needs. A previous sign-up on another
    /// host goes first: that server asked its own questions.
    func start() {
        validateCustomServer()
        guard canConnect else { return }
        let newHost = serverHost
        if started, newHost != host {
            cancel()
        }
        host = newHost
        connect()
    }

    /// Ask the provider the sign-in card chose, by the connection its
    /// provider screen named, as anotherim-js's card asks it at once on
    /// opening Create an account (`views/signin-card.ts`, `#ask`).
    func ask(_ server: String, endpoint: AccountEndpoint) {
        let domain = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let known = availableServers.first(where: { $0 != .manual && $0.domain == domain }) {
            selectedServer = known
            customServer = ""
        } else {
            selectedServer = .manual
            customServer = domain
        }
        websocketURL = endpoint.websocketURL
        dialHost = endpoint.host
        dialPort = endpoint.port
        directTLS = endpoint.directTLS
        start()
    }

    /// Fetch a fresh form -- a rejected submit can have spent the one behind
    /// it, and a CAPTCHA expires either way. The backend replaces a session
    /// with the same token, so no cancel goes first, and the answers already
    /// typed go back into the new form.
    func retry() {
        guard !host.isEmpty else { return }
        connect()
    }

    /// Send the answers: every drawn field that is not `fixed`, empty ones
    /// included (leaving one out keeps what the server had put there). A
    /// `*-multi` answer goes as a list, the rest as one string.
    func submit() {
        guard let form, phase == .ready, isInputValid else { return }
        var submission: [String: JSONValue] = [:]
        for field in form.fields where !field.isHidden && field.type != "fixed" {
            let given = values[field.variable] ?? field.values
            if field.isMulti {
                submission[field.variable] = JSONValue(given)
            } else {
                submission[field.variable] = .string(given.first ?? "")
            }
        }
        phase = .submitting
        Task { [appEnv, token] in
            guard let api = try? appEnv.api() else { return }
            await api.registerSubmit(token: token, values: submission)
        }
    }

    /// Answer with the picture instead of the proof of work, or back; a new
    /// `Form` follows with the form rebuilt.
    func usePicture(_ on: Bool) {
        guard started, canChooseChallenge else { return }
        wantsPicture = on
        Task { [appEnv, token] in
            guard let api = try? appEnv.api() else { return }
            await api.registerSetChallenge(token: token, challenge: on ? "captcha" : "pow")
        }
    }

    /// End the session, if there is one, and forget everything but the server choice.
    func cancel() {
        endSession()
        formAsked &+= 1
        formSpent = false
        wantsPicture = false
        form = nil
        media = [:]
        values = [:]
        confirmPassword = ""
        challenges = []
        challenge = ""
        phase = .idle
    }

    /// Back to the form (or to the server choice when none came), keeping
    /// what was typed. After a refused submit the form's challenge is spent,
    /// so a fresh form is fetched with the answers put back, as the alert's
    /// Retry does.
    func dismissError() {
        guard case .error = phase else { return }
        if formSpent {
            retry()
            return
        }
        phase = form == nil ? .idle : .ready
    }

    func validateCustomServer() {
        guard isManualServer else {
            customServerError = nil
            return
        }
        guard !customServer.isEmpty else {
            customServerError = nil
            return
        }
        let server = customServer.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$"#
        customServerError = server.range(of: pattern, options: .regularExpression) == nil
            ? String(localized: .registrationManualServerErrorInvalid)
            : nil
    }
}

// MARK: - The flow
private extension RegistrationViewModel {
    func connect() {
        guard let runtime = try? appEnv.xmppRuntime() else {
            phase = .error(XMPPError.notRunning.message)
            return
        }
        let subscribed = subscribeIfNeeded(runtime: runtime)
        started = true
        formSpent = false
        formAsked &+= 1
        // A picture's answer belongs to the challenge going away.
        for variable in mediaVariables {
            values[variable] = nil
        }
        media = [:]
        phase = .connecting
        let endpoint = accountEndpoint
        let challenge = wantsPicture ? "captcha" : nil
        Task { [host, token] in
            await subscribed.value
            await runtime.api.registerConnect(
                token: token,
                domain: host,
                host: endpoint.host.isEmpty ? nil : endpoint.host,
                port: endpoint.port,
                tls: endpoint.directTLS ? "direct" : nil,
                url: endpoint.websocketURL.isEmpty ? nil : endpoint.websocketURL,
                challenge: challenge
            )
        }
    }

    /// Subscribe once; the task is done when the runtime has the stream.
    func subscribeIfNeeded(runtime: XMPPRuntime) -> Task<Void, Never> {
        if let subscribed { return subscribed }
        let task = Task { [weak self] in
            let events = await runtime.events(where: RegistrationViewModel.wants)
            guard let self, !Task.isCancelled else { return }
            self.eventsTask = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled, let self else { return }
                    await self.handle(event, runtime: runtime)
                }
            }
        }
        subscribed = task
        return task
    }

    /// The kinds `handle` acts on, picked on the runtime: the `register`
    /// events alone (whose token is checked in `handle`).
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .registerForm, .registerMediaReady, .registerSuccess, .registerError: return true
        default: return false
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        switch event.kind {
        case .registerForm(let token, let challenges, let challenge) where token == self.token:
            self.challenges = challenges
            self.challenge = challenge
            await askForm(runtime: runtime)

        case .registerMediaReady(let token, let variable) where token == self.token:
            await askMedia(variable, runtime: runtime)

        case .registerSuccess(let token) where token == self.token:
            await registered()

        case .registerError(let token, let message) where token == self.token:
            if phase == .submitting {
                formSpent = true
            }
            phase = .error(message.isEmpty ? String(localized: .registrationErrorUnknown) : message)

        default:
            break
        }
    }

    func askForm(runtime: XMPPRuntime) async {
        formAsked &+= 1
        let asked = formAsked
        do {
            let form = try await runtime.api.registerForm(token: token)
            guard asked == formAsked else { return }
            // What was typed before a retry goes back over what the server pre-filled.
            var merged = values
            for field in form.fields where !field.isHidden && merged[field.variable] == nil {
                merged[field.variable] = field.values
            }
            values = merged
            self.form = form
            phase = .ready
        } catch {
            guard asked == formAsked else { return }
            phase = .error(XMPPError.from(error).message)
        }
    }

    func askMedia(_ variable: String, runtime: XMPPRuntime) async {
        guard !variable.isEmpty else { return }
        let asked = formAsked
        // A CAPTCHA whose bytes never came leaves the field without its
        // picture, which says as much as an error line would.
        guard
            let data = try? await runtime.api.registerMedia(token: token, variable: variable),
            asked == formAsked,
            // The server's picture, decoded no larger than the form draws it.
            let image = PeerImageDecoder.image(from: data, maxPixelSize: 600, limit: .small)
        else { return }
        media[variable] = image
    }

    /// The account that was made: the `username` answer, with the host added
    /// when the server asked for the node only. It signs in as any account
    /// does (`AppEnvironment.login`), so the screen moves on only once it is
    /// connected; one that cannot sign in is removed again and the reason
    /// shown, rather than left behind dead.
    func registered() async {
        // The session's work is done: its connection goes now.
        endSession()
        let user = value(for: "username").trimmingCharacters(in: .whitespacesAndNewlines)
        let jidText = user.contains("@") ? user : (user.isEmpty || host.isEmpty ? "" : "\(user)@\(host)")
        guard let jid = try? BareJID(jidText) else {
            finishWithError(String(
                localized: "Registration.success.noUsername",
                defaultValue: "The account was created. Sign in with it from the welcome screen."
            ))
            return
        }
        do {
            try await appEnv.login(jid, password: value(for: "password"), endpoint: accountEndpoint)
            phase = .completed(jid)
        } catch {
            let reason = SignInModel.message(for: error)
            finishWithError(String(
                localized: "Registration.success.signInFailed",
                defaultValue: "The account \(jid.rawValue) was created, but signing in failed: \(reason) Sign in with it from the welcome screen."
            ))
        }
    }

    /// How the sign-up dials, and the new account after it.
    var accountEndpoint: AccountEndpoint {
        AccountEndpoint(
            host: dialHost,
            port: dialPort,
            directTLS: directTLS,
            websocketURL: websocketURL.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func endSession() {
        guard started else { return }
        started = false
        Task { [appEnv, token] in
            guard let api = try? appEnv.api() else { return }
            await api.registerCancel(token: token)
        }
    }

    /// An error after the account was made: there is no form left to send
    /// again, so OK goes back to the server choice.
    func finishWithError(_ message: String) {
        formAsked &+= 1
        formSpent = false
        form = nil
        media = [:]
        challenges = []
        challenge = ""
        phase = .error(message)
    }
}

// MARK: - Supporting types
struct RegistrationServer: Identifiable, Equatable, Hashable, UniversalInputSelectionElement {
    let id: String
    let domain: String
    let text: String?
    let icon: Image? = nil

    static let anotherIM = RegistrationServer(id: "another.im", domain: "another.im", text: "another.im")
    static let conversationsIM = RegistrationServer(id: "conversations.im", domain: "conversations.im", text: "conversations.im")
    static let manual = RegistrationServer(id: "manual", domain: "", text: String(localized: .registrationServerManual))

    static func == (lhs: RegistrationServer, rhs: RegistrationServer) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// One `list-single` option, for the drop-down.
struct RegistrationOption: Identifiable, Equatable, Hashable, UniversalInputSelectionElement {
    let id: String
    let text: String?
    let icon: Image? = nil

    init(_ option: DataFormOption) {
        id = option.value
        text = option.label.isEmpty ? option.value : option.label
    }

    static func == (lhs: RegistrationOption, rhs: RegistrationOption) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
