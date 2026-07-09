import another_xmpp
import Foundation
import SwiftUI

// MARK: - Enums
enum RegistrationPhase: Equatable {
    case idle
    case inProgress
    case captchaRequired(RegistrationCaptchaState)
    case certApprovalRequested(another_xmpp.ClientCertificateTrustChallenge)
    case error(String)
}

// MARK: - Model
@MainActor final class RegistrationViewModel: ObservableObject {
    @Published var selectedServer: RegistrationServer?
    @Published var customServer = ""
    @Published var customServerError: String?
    @Published var username = ""
    @Published var usernameError: String?
    @Published var password = ""
    @Published var passwordError: String?
    @Published var confirmPassword = ""
    @Published var confirmPasswordError: String?
    @Published var captcha = ""
    @Published var captchaError: String?
    @Published private(set) var captchaState: RegistrationCaptchaState?
    @Published private(set) var registrationPhase: RegistrationPhase = .idle

    let availableServers: [RegistrationServer] = [.anotherIM, .conversationsIM, .manual]

    private let appEnv: AppEnvironment
    private let worker: RegistrationWorker
    private var attemptNumber = 0
    private var challengeUsername = ""
    private var challengePassword = ""

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        selectedServer = .anotherIM
        worker = RegistrationWorker(runtime: appEnv.clients)
    }

    var isManualServer: Bool {
        selectedServer == .manual
    }

    var isInputValid: Bool {
        makeBareJid() != nil
            && (!isManualServer || customServerError == nil)
            && !password.isEmpty
            && !confirmPassword.isEmpty
            && usernameError == nil
            && passwordError == nil
            && confirmPasswordError == nil
    }

    var isLoading: Bool {
        switch registrationPhase {
        case .inProgress, .certApprovalRequested:
            true

        case .idle, .captchaRequired, .error:
            false
        }
    }
}

// MARK: - Actions
extension RegistrationViewModel {
    func submit() async {
        if captchaState == nil {
            await startRegistration(keepingCaptchaError: false)
        } else {
            await submitCaptcha()
        }
    }

    func reloadCaptcha() async {
        guard captchaState != nil else { return }
        captcha = ""
        await startRegistration(keepingCaptchaError: true)
    }

    func approveCert() async {
        await worker.finishCertChallenge(approved: true)
    }

    func rejectCert() async {
        await worker.finishCertChallenge(approved: false)
    }

    func reset() async {
        attemptNumber += 1
        await worker.reset()
        resetChallenge()
        registrationPhase = .idle
    }
}

// MARK: - Registration flow
private extension RegistrationViewModel {
    func startRegistration(keepingCaptchaError: Bool) async {
        attemptNumber += 1
        let currentAttemptNumber = attemptNumber
        let savedCaptchaError = captchaError

        validateCustomServer()
        validateUsername()
        validatePassword()
        validateConfirmPassword()

        guard isInputValid, let bareJid = makeBareJid() else {
            registrationPhase = .error(RegistrationError.invalidInput.localizedText)
            return
        }
        guard let store = appEnv.store else {
            registrationPhase = .error(RegistrationError.unknown.localizedText)
            return
        }

        challengeUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        challengePassword = password
        resetChallenge()
        if keepingCaptchaError {
            captchaError = savedCaptchaError
        }
        registrationPhase = .inProgress

        do {
            let context = try appEnv.clientsContext()
            appEnv.startClientLifecycleObserver()
            try await worker.tryRegister(
                bareJid: bareJid,
                password: password,
                store: store,
                context: context,
                setPhase: { [weak self] phase in
                    guard self?.attemptNumber == currentAttemptNumber else { return }
                    self?.setRegistrationPhase(phase)
                }
            )
            guard attemptNumber == currentAttemptNumber else { return }
            await appEnv.syncPushRegistrations()
            await appEnv.refreshAppState()
            registrationPhase = .idle
            await worker.reset()
        } catch RegistrationError.captchaRejected {
            guard attemptNumber == currentAttemptNumber else { return }
            captchaError = L10n.Registration.Captcha.error
            await worker.reset()
            await startRegistration(keepingCaptchaError: true)
        } catch let failure as RegistrationError {
            guard attemptNumber == currentAttemptNumber else { return }
            password = ""
            confirmPassword = ""
            resetChallenge()
            registrationPhase = .error(failure.localizedText)
            await worker.reset()
        } catch {
            guard attemptNumber == currentAttemptNumber else { return }
            password = ""
            confirmPassword = ""
            resetChallenge()
            registrationPhase = .error(RegistrationError.unknown.localizedText)
            await worker.reset()
        }
    }

    func submitCaptcha() async {
        guard let captchaState else { return }
        let trimmedCaptcha = captcha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCaptcha.isEmpty else {
            captchaError = L10n.Registration.Captcha.error
            return
        }

        captchaError = nil
        registrationPhase = .inProgress
        var values = captchaState.values
        values[captchaState.fieldName] = trimmedCaptcha
        values["username"] = challengeUsername
        values["password"] = challengePassword
        await worker.submitRegistrationForm(.init(singleValues: values))
    }

    func setRegistrationPhase(_ phase: RegistrationPhase) {
        registrationPhase = phase
        guard case .captchaRequired(let state) = phase else { return }
        captchaState = state
        captcha = ""
    }

    func resetChallenge() {
        captcha = ""
        captchaError = nil
        captchaState = nil
    }

    func makeBareJid() -> BareJID? {
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedServer = serverHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUsername.contains("@"), !trimmedServer.contains("@") else { return nil }
        guard !trimmedUsername.isEmpty, !trimmedServer.isEmpty else { return nil }
        let bareJid = try? BareJID("\(trimmedUsername)@\(trimmedServer)")
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
    }

    var serverHost: String {
        if isManualServer {
            return customServer.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return selectedServer?.domain ?? ""
    }
}

// MARK: - Validations
extension RegistrationViewModel {
    func validateCustomServer() {
        guard isManualServer else {
            customServerError = nil
            return
        }
        guard !customServer.isEmpty else {
            customServerError = nil
            return
        }
        let trimmedServer = customServer.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}(?::\d{1,5})?$"#
        customServerError = trimmedServer.range(of: pattern, options: .regularExpression) == nil
            ? L10n.Registration.ManualServer.Error.invalid
            : nil
    }

    func validateUsername() {
        guard !username.isEmpty else {
            usernameError = nil
            return
        }
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedUsername.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil else {
            usernameError = L10n.Registration.Username.Error.symbols
            return
        }
        usernameError = nil
    }

    func validatePassword() {
        guard !password.isEmpty else {
            passwordError = nil
            return
        }
        var errors: [String] = []
        if password.count < 8 {
            errors.append(L10n.Registration.Password.Error.Validation.characters)
        }
        if password.range(of: #"\d"#, options: .regularExpression) == nil {
            errors.append(L10n.Registration.Password.Error.Validation.number)
        }
        if password.range(of: #"[A-Z]"#, options: .regularExpression) == nil {
            errors.append(L10n.Registration.Password.Error.Validation.uppercase)
        }
        if password.range(of: #"[a-z]"#, options: .regularExpression) == nil {
            errors.append(L10n.Registration.Password.Error.Validation.lowercase)
        }
        if password.range(of: #"[^\w\s]"#, options: .regularExpression) == nil {
            errors.append(L10n.Registration.Password.Error.Validation.specialChar)
        }
        if !errors.isEmpty {
            errors.insert(L10n.Registration.Password.Error.Validation.title, at: 0)
            passwordError = errors.joined()
            return
        }
        passwordError = nil
        validateConfirmPassword()
    }

    func validateConfirmPassword() {
        guard !confirmPassword.isEmpty else {
            confirmPasswordError = nil
            return
        }
        confirmPasswordError = password == confirmPassword ? nil : L10n.Registration.ConfirmPassword.error
    }
}

// MARK: - Worker
private final actor RegistrationWorker {
    private let runtime: ClientsRuntime
    private var client: XMPPClientProto?
    private var certificateContinuation: CheckedContinuation<Bool, Never>?
    private var registrationContinuation: CheckedContinuation<RegistrationFormSubmission?, Never>?

    init(runtime: ClientsRuntime) {
        self.runtime = runtime
    }

    func tryRegister(
        bareJid: BareJID,
        password: String,
        store: AccountsStore,
        context: ClientsRuntimeContext,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async throws {
        resetCertificate(false)
        resetRegistrationForm(nil)
        await client?.dispatch(.disconnect)
        client = nil
        let client = try await runtime.makeRegistrationClient(
            bareJid: bareJid,
            password: password,
            ctx: context
        )
        self.client = client

        let trustedFingerprints = try await register(client: client, setPhase: setPhase)
        try await runtime.saveAccountAndStartClient(
            bareJid: bareJid,
            password: password,
            store: store,
            ctx: context,
            trustedFingerprints: trustedFingerprints
        )
        self.client = nil
    }

    func submitRegistrationForm(_ submission: RegistrationFormSubmission) {
        resetRegistrationForm(submission)
    }

    func finishCertChallenge(approved: Bool) {
        resetCertificate(approved)
    }

    func reset() async {
        resetCertificate(false)
        resetRegistrationForm(nil)
        await client?.dispatch(.disconnect)
        client = nil
    }

    private func register(
        client: XMPPClientProto,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async throws -> Set<String> {
        var trustedFingerprints = Set<String>()
        let events = await client.events

        await client.dispatch(.connect)

        for await event in events {
            try Task.checkCancellation()
            switch event {
            case .registration(.succeeded):
                await client.dispatch(.disconnect)
                return trustedFingerprints

            case .registration(.failed(let reason)):
                await client.dispatch(.disconnect)
                throw RegistrationError(reason: reason)

            case .registration(.challengeReceived(let challenge)):
                await setPhase(.captchaRequired(RegistrationCaptchaState(challenge: challenge)))
                guard let submission = await waitRegistrationForm() else {
                    throw RegistrationError.streamClosed
                }
                await client.dispatch(.registration(.submit(submission)))

            case .connection(.failed(let reason)):
                await client.dispatch(.disconnect)
                throw RegistrationError(reason: reason)

            case .connection(.disconnected(let reason)):
                throw RegistrationError(reason: reason)

            case .security(.certificateTrustApprovalRequested(let challenge)):
                await setPhase(.certApprovalRequested(challenge))
                let approved = await waitCertificateDecision()
                if approved {
                    trustedFingerprints.insert(challenge.fingerprintSHA256)
                    await setPhase(.inProgress)
                    await client.dispatch(
                        .security(.approveTemporaryCertificate(challengeId: challenge.id))
                    )
                } else {
                    await client.dispatch(
                        .security(.rejectCertificate(challengeId: challenge.id))
                    )
                    throw RegistrationError.certificateRejected
                }

            case .security(.certificateTrustDecisionFailed):
                await client.dispatch(.disconnect)
                throw RegistrationError.certificateApprovalFailed

            default:
                break
            }
        }

        await client.dispatch(.disconnect)
        throw RegistrationError.streamClosed
    }

    private func waitCertificateDecision() async -> Bool {
        resetCertificate(false)
        return await withCheckedContinuation { continuation in
            certificateContinuation = continuation
        }
    }

    private func waitRegistrationForm() async -> RegistrationFormSubmission? {
        resetRegistrationForm(nil)
        return await withCheckedContinuation { continuation in
            registrationContinuation = continuation
        }
    }

    private func resetCertificate(_ approved: Bool) {
        certificateContinuation?.resume(returning: approved)
        certificateContinuation = nil
    }

    private func resetRegistrationForm(_ submission: RegistrationFormSubmission?) {
        registrationContinuation?.resume(returning: submission)
        registrationContinuation = nil
    }
}

// MARK: - Supporting types
struct RegistrationServer: Identifiable, Equatable, Hashable, UniversalInputSelectionElement {
    let id: String
    let domain: String
    let text: String?
    let icon: Image? = nil

    static let anotherIM = RegistrationServer(
        id: "another.im",
        domain: "another.im",
        text: "another.im"
    )

    static let conversationsIM = RegistrationServer(
        id: "conversations.im",
        domain: "conversations.im",
        text: "conversations.im"
    )

    static let manual = RegistrationServer(
        id: "manual",
        domain: "",
        text: L10n.Registration.Server.manual
    )

    static func == (
        lhs: RegistrationServer,
        rhs: RegistrationServer
    ) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct RegistrationCaptchaState: Equatable {
    let values: [String: String]
    let fieldName: String
    let imageData: Data?
    let imageURL: URL?
    let fallbackURL: URL?

    init(challenge: RegistrationChallenge) {
        var values: [String: String] = [:]

        for field in challenge.dataForm?.fields ?? [] {
            guard let variable = field.variable else { continue }
            values[variable] = field.values.first ?? field.options.first?.value ?? ""
        }
        for field in challenge.legacyFields {
            values[field.name] = field.value ?? values[field.name] ?? ""
        }

        self.values = values
        fieldName = Self.captchaFieldName(challenge: challenge)
        imageData = Self.imageData(challenge: challenge)
        imageURL = Self.imageURL(challenge: challenge)
        fallbackURL = Self.fallbackURL(challenge: challenge)
    }

    private static func captchaFieldName(challenge: RegistrationChallenge) -> String {
        let visibleFields = challenge.dataForm?.fields.filter(shouldShowDataFormField) ?? []

        if let field = visibleFields.first(where: hasImage)?.variable {
            return field
        }
        if let field = visibleFields.first(where: hasCaptchaName)?.variable {
            return field
        }
        if let field = visibleFields.first(where: \.required)?.variable {
            return field
        }
        if let field = challenge.legacyFields.first(where: hasCaptchaName)?.name {
            return field
        }
        return "ocr"
    }

    private static func hasImage(_ field: DataFormField) -> Bool {
        field.media.flatMap(\.uris).contains { $0.type.hasPrefix("image/") }
    }

    private static func hasCaptchaName(_ field: DataFormField) -> Bool {
        let variable = field.variable?.lowercased() ?? ""
        return variable.contains("captcha") || variable.contains("ocr")
    }

    private static func hasCaptchaName(_ field: LegacyRegistrationField) -> Bool {
        let name = field.name.lowercased()
        return name.contains("captcha") || name.contains("ocr")
    }

    private static func imageData(challenge: RegistrationChallenge) -> Data? {
        for field in challenge.dataForm?.fields ?? [] {
            for uri in field.media.flatMap(\.uris)
                where uri.type.hasPrefix("image/") && uri.uri.lowercased().hasPrefix("cid:")
            // swiftlint:disable:next opening_brace
            {
                if let data = challenge.bitsOfBinaryData(forURI: uri.uri)?.data {
                    return data
                }
            }
        }
        return nil
    }

    private static func imageURL(challenge: RegistrationChallenge) -> URL? {
        for field in challenge.dataForm?.fields ?? [] {
            for uri in field.media.flatMap(\.uris) where uri.type.hasPrefix("image/") {
                let value = uri.uri.lowercased()
                if value.hasPrefix("http://") || value.hasPrefix("https://") {
                    return URL(string: uri.uri)
                }
            }
        }
        return nil
    }

    private static func fallbackURL(challenge: RegistrationChallenge) -> URL? {
        if let fallbackURL = challenge.fallbackURL, let url = URL(string: fallbackURL) {
            return url
        }

        return challenge.dataForm?.fields
            .first { $0.variable == "captcha-fallback-url" }
            .flatMap { $0.values.first }
            .flatMap { URL(string: $0) }
    }

    private static func shouldShowDataFormField(_ field: DataFormField) -> Bool {
        guard let variable = field.variable else { return false }
        guard field.effectiveType != .fixed, field.effectiveType != .hidden else { return false }
        return variable != "username" && variable != "password" && variable != "captcha-fallback-url"
    }
}

private enum RegistrationError: Error, Equatable {
    case invalidInput
    case registrationUnavailable
    case usernameTaken
    case tooManyRequests
    case captchaRejected
    case certificateRejected
    case certificateApprovalFailed
    case connectionFailed
    case streamClosed
    case unknown

    var localizedText: String {
        switch self {
        case .invalidInput:
            L10n.Registration.Error.invalidInput

        case .registrationUnavailable:
            L10n.Registration.Error.notAvailable

        case .usernameTaken:
            L10n.Registration.Username.Error.inUse

        case .tooManyRequests:
            L10n.Registration.Error.tooManyRequests

        case .captchaRejected:
            L10n.Registration.Captcha.error

        case .certificateRejected:
            L10n.Login.Error.certificateRejected

        case .certificateApprovalFailed:
            L10n.Login.Error.certificateApprovalFailed

        case .connectionFailed:
            L10n.Login.Error.connectionFailed

        case .streamClosed:
            L10n.Login.Error.streamClosed

        case .unknown:
            L10n.Registration.Error.unknown
        }
    }

    init(reason: String) {
        let reason = reason.lowercased()
        if reason.contains("conflict") || reason.contains("userexists") || reason.contains("already") {
            self = .usernameTaken
        } else if reason.contains("policy-violation") || reason.contains("too-many") || reason.contains("resource-constraint") {
            self = .tooManyRequests
        } else if reason.contains("captcha") || reason.contains("ocr") {
            self = .captchaRejected
        } else if reason.contains("registration") && (reason.contains("not") || reason.contains("unsupported")) {
            self = .registrationUnavailable
        } else if reason.contains("certificate rejected") {
            self = .certificateRejected
        } else if reason.contains("connectionunavailable") || reason.contains("connection unavailable") {
            self = .connectionFailed
        } else {
            self = .unknown
        }
    }
}
