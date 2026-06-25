import another_xmpp
import Foundation
import SwiftUI

// MARK: - Enums
enum RegistrationPhase: Equatable {
    case idle
    case startRegistration
    case captchaRequired(RegistrationCaptchaState)
    case certApprovalRequested(another_xmpp.ClientCertificateTrustChallenge)
    case error(String)
}

enum RegistrationError: Error, Equatable {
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
            "Check registration fields"

        case .registrationUnavailable:
            "Registration is not available on this server"

        case .usernameTaken:
            "This username is already taken"

        case .tooManyRequests:
            "Too many registration attempts"

        case .captchaRejected:
            "Wrong verification code. Try again."

        case .certificateRejected:
            L10n.Login.Error.certificateRejected

        case .certificateApprovalFailed:
            L10n.Login.Error.certificateApprovalFailed

        case .connectionFailed:
            L10n.Login.Error.connectionFailed

        case .streamClosed:
            L10n.Login.Error.streamClosed

        case .unknown:
            "Could not create account"
        }
    }

    init(reason: String) {
        let normalizedReason = reason.lowercased()
        if normalizedReason.contains("conflict") || normalizedReason.contains("already") {
            self = .usernameTaken
        } else if normalizedReason.contains("too-many") || normalizedReason.contains("resource-constraint") {
            self = .tooManyRequests
        } else if normalizedReason.contains("captcha") {
            self = .captchaRejected
        } else if normalizedReason.contains("registration") && normalizedReason.contains("not") {
            self = .registrationUnavailable
        } else if normalizedReason.contains("certificate rejected") {
            self = .certificateRejected
        } else if
            normalizedReason.contains("connectionunavailable")
            || normalizedReason.contains("connection unavailable")
        {
            self = .connectionFailed
        } else {
            self = .unknown
        }
    }
}

// MARK: - Model
@MainActor final class RegistrationViewModel: ObservableObject {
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

    private let appEnv: AppEnvironment
    private let worker: RegistrationWorker
    private let registrationDomain = "another.im"

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        worker = RegistrationWorker(runtime: appEnv.clients)
    }

    var isInputValid: Bool {
        makeBareJid() != nil
            && !password.isEmpty
            && !confirmPassword.isEmpty
            && usernameError == nil
            && passwordError == nil
            && confirmPasswordError == nil
    }

    var isLoading: Bool {
        switch registrationPhase {
        case .startRegistration, .certApprovalRequested:
            true

        case .idle, .captchaRequired, .error:
            false
        }
    }

    func submit() async {
        if captchaState == nil {
            await tryRegister()
        } else {
            await submitCaptcha()
        }
    }

    func tryRegister() async {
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

        resetCaptcha()
        registrationPhase = .startRegistration
        do {
            let ctx = try appEnv.clientsContext()
            try await worker.tryRegister(
                bareJid: bareJid,
                password: password,
                store: store,
                ctx: ctx,
                setPhase: { [weak self] phase in
                    self?.setRegistrationPhase(phase)
                }
            )
            await appEnv.syncPushRegistrations()
            await appEnv.refreshAppState()
            registrationPhase = .idle
            await worker.reset()
        } catch let failure as RegistrationError {
            registrationPhase = .error(failure.localizedText)
            await worker.reset()
        } catch {
            registrationPhase = .error(RegistrationError.unknown.localizedText)
            await worker.reset()
        }
    }

    func submitCaptcha() async {
        guard let captchaState else { return }
        let trimmedCaptcha = captcha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCaptcha.isEmpty else {
            captchaError = "Enter verification code"
            return
        }

        captchaError = nil
        registrationPhase = .startRegistration
        var values = captchaState.values
        values[captchaState.fieldName] = trimmedCaptcha
        values["username"] = username.trimmingCharacters(in: .whitespacesAndNewlines)
        values["password"] = password
        await worker.submitRegistrationForm(.init(singleValues: values))
    }

    func approveCert() async {
        await worker.finishCertChallenge(approved: true)
    }

    func rejectCert() async {
        await worker.finishCertChallenge(approved: false)
    }

    func reset() async {
        await worker.reset()
        resetCaptcha()
        registrationPhase = .idle
    }

    private func setRegistrationPhase(_ phase: RegistrationPhase) {
        registrationPhase = phase
        if case let .captchaRequired(state) = phase {
            captchaState = state
            captcha = ""
        }
    }

    private func resetCaptcha() {
        captcha = ""
        captchaError = nil
        captchaState = nil
    }
}

// MARK: - Validations
extension RegistrationViewModel {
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

    private func makeBareJid() -> BareJID? {
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUsername.contains("@") else { return nil }
        guard !trimmedUsername.isEmpty else { return nil }
        let bareJid = try? BareJID("\(trimmedUsername)@\(registrationDomain)")
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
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
        ctx: ClientsRuntimeContext,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async throws {
        resetCertificate(false)
        resetRegistrationForm(nil)
        let client = try await runtime.makeRegistrationClient(bareJid: bareJid, password: password, ctx: ctx)
        self.client = client

        let trustedCertificateFingerprints = try await register(client: client, setPhase: setPhase)
        _ = try await runtime.saveAccountAndStartClient(
            bareJid: bareJid,
            password: password,
            store: store,
            ctx: ctx,
            trustedFingerprints: trustedCertificateFingerprints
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

    func register(
        client: XMPPClientProto,
        setPhase: @escaping @MainActor @Sendable (RegistrationPhase) -> Void
    ) async throws -> Set<String> {
        var approvedFingerprints = Set<String>()
        let events = await client.events

        await client.dispatch(.connect)

        for await event in events {
            try Task.checkCancellation()
            switch event {
            case .registration(.succeeded):
                await client.dispatch(.disconnect)
                return approvedFingerprints

            case let .registration(.failed(reason)):
                await client.dispatch(.disconnect)
                throw RegistrationError(reason: reason)

            case let .registration(.challengeReceived(challenge)):
                let state = RegistrationCaptchaState(challenge: challenge)
                await setPhase(.captchaRequired(state))
                guard let submission = await waitRegistrationForm() else {
                    throw RegistrationError.streamClosed
                }
                await client.dispatch(.registration(.submit(submission)))

            case let .connection(.failed(reason)):
                await client.dispatch(.disconnect)
                throw RegistrationError(reason: reason)

            case let .connection(.disconnected(reason)):
                throw RegistrationError(reason: reason)

            case let .security(.certificateTrustApprovalRequested(challenge)):
                await setPhase(.certApprovalRequested(challenge))

                let approved = await waitCertificateDecision()

                if approved {
                    await setPhase(.startRegistration)
                    approvedFingerprints.insert(challenge.fingerprintSHA256)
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

// MARK: - Captcha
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
        if let field = challenge.legacyFields.first(where: { $0.name.lowercased().contains("captcha") })?.name {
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

    private static func imageData(challenge: RegistrationChallenge) -> Data? {
        for field in challenge.dataForm?.fields ?? [] {
            for uri in field.media.flatMap(\.uris)
                where uri.type.hasPrefix("image/") && uri.uri.lowercased().hasPrefix("cid:")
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
