import AnotherXMPPC
import Foundation
import SwiftUI

// MARK: - Enums
enum RegistrationPhase: Equatable {
    case idle
    case inProgress
    case captchaRequired(RegistrationCaptchaState)
    case certApprovalRequested(CertificateChallenge)
    case completed(BareJID)
    case error(String)
}

// MARK: - Model
@MainActor
final class RegistrationViewModel: ObservableObject {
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
    private let worker = RegistrationWorker()
    private var registrationTask: Task<Void, Never>?
    private var attemptNumber = 0
    private var challengeUsername = ""
    private var challengePassword = ""

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        selectedServer = .anotherIM
    }

    deinit {
        registrationTask?.cancel()
    }

    var isManualServer: Bool {
        selectedServer == .manual
    }

    var isInputValid: Bool {
        makeBareJID() != nil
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

        case .idle, .captchaRequired, .completed, .error:
            false
        }
    }
}

// MARK: - Actions
extension RegistrationViewModel {
    func submit() {
        if captchaState == nil {
            beginRegistration(keepingCaptchaError: false)
        } else {
            Task {
                await submitCaptcha()
            }
        }
    }

    func reloadCaptcha() {
        guard captchaState != nil else { return }
        captcha = ""
        registrationTask?.cancel()
        registrationTask = nil
        beginRegistration(keepingCaptchaError: true)
    }

    func approveCert() async {
        await worker.finishCertificateChallenge(approved: true)
    }

    func rejectCert() async {
        await worker.finishCertificateChallenge(approved: false)
    }

    func reset() async {
        attemptNumber += 1
        registrationTask?.cancel()
        registrationTask = nil
        await worker.reset()
        resetChallenge()
        registrationPhase = .idle
    }
}

// MARK: - Registration flow
private extension RegistrationViewModel {
    func beginRegistration(keepingCaptchaError: Bool) {
        guard registrationTask == nil else { return }
        attemptNumber += 1
        let currentAttempt = attemptNumber
        registrationTask = Task { [weak self] in
            guard let self else { return }
            await performRegistration(
                keepingCaptchaError: keepingCaptchaError,
                attempt: currentAttempt
            )
        }
    }

    func performRegistration(
        keepingCaptchaError: Bool,
        attempt currentAttempt: Int
    ) async {
        defer {
            if attemptNumber == currentAttempt {
                registrationTask = nil
            }
        }
        let savedCaptchaError = captchaError

        validateCustomServer()
        validateUsername()
        validatePassword()
        validateConfirmPassword()

        guard isInputValid, let bareJID = makeBareJID() else {
            registrationPhase = .error(RegistrationError.invalidInput.localizedText)
            return
        }

        challengeUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        challengePassword = password
        if keepingCaptchaError {
            captcha = ""
            captchaError = savedCaptchaError
        } else {
            resetChallenge()
        }
        registrationPhase = .inProgress

        do {
            try await appEnv.ensureAccountCanBeAdded(bareJID)
            let runtime = try appEnv.xmppRuntime()
            let applicationSupportURL = try appEnv.vault.applicationSupportURL
            let result = try await worker.register(
                account: AccountRecord.provisional(bareJID: bareJID, password: password),
                serviceDomain: serverHost,
                username: challengeUsername,
                runtime: runtime,
                applicationSupportURL: applicationSupportURL
            ) { [weak self] phase in
                guard self?.attemptNumber == currentAttempt else { return }
                self?.setRegistrationPhase(phase)
            }

            guard attemptNumber == currentAttempt else { return }
            try await appEnv.saveAndStartAccount(
                result.account,
                provisionalClientID: result.clientID,
                onPromoted: {
                    await self.worker.forgetProvisionalClient()
                }
            )
            registrationPhase = .completed(result.account.bareJID)
        } catch is CancellationError {
            if attemptNumber == currentAttempt {
                await worker.reset()
            }
        } catch is AccountManagementError {
            await handleRegistrationFailure(.accountAlreadyExists, attempt: currentAttempt)
        } catch let error as RegistrationError {
            await handleRegistrationFailure(error, attempt: currentAttempt)
        } catch let error as XMPPError {
            await handleRegistrationFailure(
                RegistrationError(error: error, captchaExpected: captchaState != nil),
                attempt: currentAttempt
            )
        } catch {
            await handleRegistrationFailure(.unknown, attempt: currentAttempt)
        }
    }

    func handleRegistrationFailure(_ error: RegistrationError, attempt: Int) async {
        guard attemptNumber == attempt else { return }

        await worker.reset()
        guard attemptNumber == attempt else { return }

        if error == .captchaRejected {
            captcha = ""
            captchaError = error.localizedText
            registrationTask = nil
            beginRegistration(keepingCaptchaError: true)
            return
        }

        resetChallenge()
        registrationPhase = .error(error.localizedText)
    }

    func submitCaptcha() async {
        guard let captchaState else { return }
        let value = captcha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            captchaError = String(localized: .registrationCaptchaError)
            return
        }

        captchaError = nil
        registrationPhase = .inProgress
        var values = captchaState.values
        values[captchaState.fieldName] = value
        if values["username"] != nil {
            values["username"] = challengeUsername
        }
        if values["password"] != nil {
            values["password"] = challengePassword
        }
        await worker.submitRegistrationValues(values)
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

    func makeBareJID() -> BareJID? {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let server = serverHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.contains("@"), !server.contains("@"), !username.isEmpty, !server.isEmpty else {
            return nil
        }
        return try? BareJID("\(username)@\(server)")
    }

    var serverHost: String {
        isManualServer
            ? customServer.trimmingCharacters(in: .whitespacesAndNewlines)
            : selectedServer?.domain ?? ""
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
        let server = customServer.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$"#
        customServerError = server.range(of: pattern, options: .regularExpression) == nil
            ? String(localized: .registrationManualServerErrorInvalid)
            : nil
    }

    func validateUsername() {
        guard !username.isEmpty else {
            usernameError = nil
            return
        }
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        usernameError = username.wholeMatch(of: /[A-Za-z0-9._-]+/) == nil
            ? String(localized: .registrationUsernameErrorSymbols)
            : nil
    }

    func validatePassword() {
        guard !password.isEmpty else {
            passwordError = nil
            return
        }

        var errors: [String] = []
        if password.count < 8 {
            errors.append(String(localized: .registrationPasswordErrorValidationCharacters))
        }
        if password.range(of: #"\d"#, options: .regularExpression) == nil {
            errors.append(String(localized: .registrationPasswordErrorValidationNumber))
        }
        if password.range(of: #"[A-Z]"#, options: .regularExpression) == nil {
            errors.append(String(localized: .registrationPasswordErrorValidationUppercase))
        }
        if password.range(of: #"[a-z]"#, options: .regularExpression) == nil {
            errors.append(String(localized: .registrationPasswordErrorValidationLowercase))
        }
        if password.range(of: #"[^\w\s]"#, options: .regularExpression) == nil {
            errors.append(String(localized: .registrationPasswordErrorValidationSpecialChar))
        }

        if errors.isEmpty {
            passwordError = nil
        } else {
            errors.insert(String(localized: .registrationPasswordErrorValidationTitle), at: 0)
            passwordError = errors.joined()
        }
        validateConfirmPassword()
    }

    func validateConfirmPassword() {
        guard !confirmPassword.isEmpty else {
            confirmPasswordError = nil
            return
        }
        confirmPasswordError = password == confirmPassword
            ? nil
            : String(localized: .registrationConfirmPasswordError)
    }
}

// MARK: - Worker
private actor RegistrationWorker {
    struct Result {
        let account: AccountRecord
        let clientID: XMPPClientID
    }

    private var runtime: XMPPRuntime?
    private var provisionalAccount: AccountRecord?
    private var provisionalClientID: XMPPClientID?
    private var applicationSupportURL: URL?
    private var certificateContinuation: CheckedContinuation<Bool, Never>?
    private var registrationContinuation: CheckedContinuation<[String: String]?, Never>?

    func register(
        account: AccountRecord,
        serviceDomain: String,
        username: String,
        runtime: XMPPRuntime,
        applicationSupportURL: URL,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async throws -> Result {
        await reset()

        let clientID = try await runtime.addRegistrationClient(
            account,
            applicationSupportURL: applicationSupportURL,
            serviceDomain: serviceDomain,
            username: username
        )
        self.runtime = runtime
        provisionalAccount = account
        provisionalClientID = clientID
        self.applicationSupportURL = applicationSupportURL

        let events = await runtime.events()
        _ = try await runtime.connect(clientID)

        for await event in events where event.clientID == clientID {
            try Task.checkCancellation()

            switch event.kind {
            case .registrationFlows(let flows):
                guard let flow = flows.first(where: Self.supportsRegistrationFlow) else {
                    throw RegistrationError.registrationUnavailable
                }
                _ = try await runtime.selectRegistrationFlow(flow.identifier, for: clientID)

            case .registrationSucceeded(let success):
                let registeredJID = try registeredBareJID(
                    success: success,
                    fallback: account.bareJID,
                    serviceDomain: serviceDomain
                )
                let registeredAccount = AccountRecord(
                    bareJID: registeredJID,
                    password: account.password,
                    enabled: account.enabled,
                    statusMessage: account.statusMessage,
                    storageID: account.storageID,
                    xmppDatabaseKey: account.xmppDatabaseKey,
                    createdAt: account.createdAt,
                    updatedAt: account.updatedAt
                )
                return Result(
                    account: registeredAccount,
                    clientID: clientID
                )

            case .registrationChallenge(let challenge):
                guard challenge.kind == .form else {
                    throw RegistrationError.registrationUnavailable
                }
                guard
                    let values = try await requestRegistrationValues(
                        challenge: challenge,
                        username: username,
                        password: account.password,
                        setPhase: setPhase
                    )
                else {
                    throw RegistrationError.streamClosed
                }
                await setPhase(.inProgress)
                _ = try await runtime.submitRegistration(values: values, for: clientID)

            case .certificateChallenge(let challenge):
                let approved = await requestCertificateDecision(
                    challenge: challenge,
                    setPhase: setPhase
                )
                if approved {
                    await setPhase(.inProgress)
                    _ = try await runtime.approveCertificate(challenge, for: clientID)
                } else {
                    _ = try? await runtime.rejectCertificate(challenge, for: clientID)
                    throw RegistrationError.certificateRejected
                }

            case .registrationFailed(let error), .error(let error):
                throw error

            case .actionResult(let result):
                if let error = result.error {
                    throw error
                }
                if result.status == .failed || result.status == .cancelled {
                    throw RegistrationError.streamClosed
                }

            case .disconnected(let error):
                if let error {
                    throw error
                }
                throw RegistrationError.streamClosed

            default:
                break
            }
        }

        throw RegistrationError.streamClosed
    }

    func submitRegistrationValues(_ values: [String: String]) {
        registrationContinuation?.resume(returning: values)
        registrationContinuation = nil
    }

    func finishCertificateChallenge(approved: Bool) {
        certificateContinuation?.resume(returning: approved)
        certificateContinuation = nil
    }

    func forgetProvisionalClient() {
        provisionalAccount = nil
        provisionalClientID = nil
        applicationSupportURL = nil
        runtime = nil
        finishCertificateChallenge(approved: false)
        registrationContinuation?.resume(returning: nil)
        registrationContinuation = nil
    }

    func reset() async {
        finishCertificateChallenge(approved: false)
        registrationContinuation?.resume(returning: nil)
        registrationContinuation = nil

        if let runtime, let provisionalClientID {
            try? await runtime.removeClient(provisionalClientID)
        }
        if let provisionalAccount, let applicationSupportURL {
            try? provisionalAccount.removeStorage(applicationSupportURL: applicationSupportURL)
        }

        provisionalAccount = nil
        provisionalClientID = nil
        applicationSupportURL = nil
        runtime = nil
    }

    private func registeredBareJID(
        success: RegistrationSuccess,
        fallback: BareJID,
        serviceDomain: String
    ) throws -> BareJID {
        if let jid = success.jid, !jid.isEmpty {
            return try BareJID(jid)
        }
        if let username = success.username, !username.isEmpty {
            return try BareJID("\(username)@\(serviceDomain)")
        }
        return fallback
    }

    private static func supportsRegistrationFlow(_ flow: RegistrationFlow) -> Bool {
        !flow.challengeTypes.isEmpty
            && flow.challengeTypes.allSatisfy { $0 == "jabber:x:data" }
    }

    private func requestCertificateDecision(
        challenge: CertificateChallenge,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async -> Bool {
        finishCertificateChallenge(approved: false)
        return await withCheckedContinuation { continuation in
            certificateContinuation = continuation
            Task { @MainActor in
                setPhase(.certApprovalRequested(challenge))
            }
        }
    }

    private func requestRegistrationValues(
        challenge: RegistrationChallenge,
        username: String,
        password: String,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async throws -> [String: String]? {
        if let captchaState = RegistrationCaptchaState(challenge: challenge) {
            registrationContinuation?.resume(returning: nil)
            registrationContinuation = nil
            return await withCheckedContinuation { continuation in
                registrationContinuation = continuation
                Task { @MainActor in
                    setPhase(.captchaRequired(captchaState))
                }
            }
        }

        var values: [String: String] = [:]
        for field in challenge.fields where !field.hidden && !field.fixed {
            values[field.variable] = field.values.first ?? ""
        }
        if values["username"] != nil {
            values["username"] = username
        }
        if values["password"] != nil {
            values["password"] = password
        }
        let unsupportedRequiredField = challenge.fields.contains { field in
            guard !field.hidden, !field.fixed, field.required else { return false }
            if field.variable == "username" || field.variable == "password" {
                return false
            }
            return (values[field.variable] ?? "").isEmpty
        }
        guard !unsupportedRequiredField else {
            throw RegistrationError.registrationUnavailable
        }
        return values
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

struct RegistrationCaptchaState: Equatable {
    let values: [String: String]
    let fieldName: String
    let imageData: Data?
    let imageURL: URL?
    let fallbackURL: URL?

    init?(challenge: RegistrationChallenge) {
        guard let fieldName = Self.captchaFieldName(challenge.fields) else {
            return nil
        }
        var values: [String: String] = [:]
        for field in challenge.fields where !field.hidden && !field.fixed {
            values[field.variable] = field.values.first ?? ""
        }

        self.values = values
        self.fieldName = fieldName
        imageData = challenge.fields
            .flatMap(\.media)
            .first { $0.mimeType.hasPrefix("image/") && $0.data != nil }?
            .data
        imageURL = challenge.fields
            .flatMap(\.media)
            .first { $0.mimeType.hasPrefix("image/") && $0.uri.hasPrefix("http") }
            .flatMap { URL(string: $0.uri) }
        fallbackURL = challenge.outOfBandURL
    }

    private static func captchaFieldName(_ fields: [RegistrationField]) -> String? {
        let visibleFields = fields.filter {
            !$0.hidden && !$0.fixed && $0.variable != "username" && $0.variable != "password"
        }
        if
            let field = visibleFields.first(where: {
                $0.media.contains { $0.mimeType.hasPrefix("image/") }
            })
        {
            return field.variable
        }
        return visibleFields.first(where: {
            let name = $0.variable.lowercased()
            return name.contains("captcha") || name.contains("ocr")
        })?.variable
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
    case serverUnavailable
    case connectionFailed
    case streamClosed
    case accountAlreadyExists
    case server(String)
    case unknown

    var localizedText: String {
        switch self {
        case .invalidInput:
            String(localized: .registrationErrorInvalidInput)

        case .registrationUnavailable:
            String(localized: .registrationErrorNotAvailable)

        case .usernameTaken:
            String(localized: .registrationUsernameErrorInUse)

        case .tooManyRequests:
            String(localized: .registrationErrorTooManyRequests)

        case .captchaRejected:
            String(localized: .registrationCaptchaError)

        case .certificateRejected:
            String(localized: .certificateErrorCertificateRejected)

        case .certificateApprovalFailed:
            String(localized: .certificateErrorCertificateApprovalFailed)

        case .serverUnavailable:
            String(localized: .loginErrorServerUnavailable)

        case .connectionFailed:
            String(localized: .loginErrorConnectionFailed)

        case .streamClosed:
            String(localized: .loginErrorStreamClosed)

        case .accountAlreadyExists:
            String(localized: .settingsAccountsErrorAlreadyExists)

        case .server(let text):
            text

        case .unknown:
            String(localized: .registrationErrorUnknown)
        }
    }

    init(error: XMPPError, captchaExpected: Bool) {
        let serverText = error.serverText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = serverText?.lowercased() ?? ""
        let captchaRejected = captchaExpected && normalized.contains("captcha")
        let usernameTaken = normalized.contains("conflict")
            || (normalized.contains("username") && normalized.contains("taken"))
        let rateLimited = normalized.contains("resource-constraint")
            || normalized.contains("policy-violation")
            || normalized.contains("too many")

        if usernameTaken {
            self = .usernameTaken
        } else if rateLimited {
            self = .tooManyRequests
        } else if captchaRejected {
            self = .captchaRejected
        } else if error.code == Int32(AXC_STATUS_UNSUPPORTED.rawValue) {
            self = .registrationUnavailable
        } else if error.code == Int32(AXC_STATUS_CERTIFICATE_UNTRUSTED.rawValue) {
            self = .certificateRejected
        } else if error.code == Int32(AXC_STATUS_TIMEOUT.rawValue) {
            self = .serverUnavailable
        } else if
            [
                AXC_STATUS_IO,
                AXC_STATUS_TLS,
                AXC_STATUS_CLOSED
            ].contains(where: { error.code == Int32($0.rawValue) })
        {
            self = .connectionFailed
        } else if let serverText, !serverText.isEmpty {
            self = .server(serverText)
        } else {
            self = .unknown
        }
    }
}
