import another_xmpp
import Foundation
import SwiftUI

@MainActor
final class RegistrationViewModel: ObservableObject, @unchecked Sendable {
    @Published var selectedServer: RegistrationServer?
    @Published var customServer = ""
    @Published var username = ""
    @Published var password = ""
    @Published var confirmPassword = ""
    @Published var challengeValues: [String: String] = [:]
    @Published var customServerError: String?
    @Published var usernameError: String?
    @Published var passwordError: String?
    @Published var confirmPasswordError: String?
    @Published var challengeErrorText: String?
    @Published var errorText: String?
    @Published var certificatePrompt: CertificateApprovalPrompt?
    @Published private(set) var challenge: RegistrationChallenge?
    @Published private(set) var isLoading = false

    let availableServers: [RegistrationServer]

    private let appEnv: AppEnvironment
    private var activeClient: XMPPClientProto?
    private var didCancel = false
    private var certificateContinuation: CheckedContinuation<Bool, Never>?
    private var challengeContinuation: CheckedContinuation<[String: String]?, Never>?

    var isManualServer: Bool {
        selectedServer == Self.customServerSentinel
    }

    var isInitialInputValid: Bool {
        let serverOK = isManualServer ? !customServer.isEmpty && customServerError == nil : selectedServer != nil
        return serverOK
            && !username.isEmpty && usernameError == nil
            && !password.isEmpty && passwordError == nil
            && !confirmPassword.isEmpty && confirmPasswordError == nil
    }

    var isChallengeInputValid: Bool {
        guard challenge != nil else { return false }
        return challengeFields.allSatisfy { field in
            !field.required || !challengeValues[field.id, default: ""].isEmpty
        }
    }

    var challengeFields: [RegistrationChallengeField] {
        guard let challenge else { return [] }
        var fields: [RegistrationChallengeField] = []

        for field in challenge.dataForm?.fields ?? [] where Self.shouldShow(field) {
            guard let variable = field.variable else { continue }
            fields.append(
                RegistrationChallengeField(
                    id: variable,
                    title: field.label?.isEmpty == false ? field.label ?? variable : variable,
                    prompt: field.description ?? "",
                    required: field.required,
                    isSecure: field.effectiveType == .textPrivate,
                    imageData: Self.imageData(for: field, in: challenge),
                    imageURL: Self.imageURL(for: field)
                )
            )
        }

        for field in challenge.legacyFields where field.name != "username" && field.name != "password" {
            fields.append(
                RegistrationChallengeField(
                    id: field.name,
                    title: field.name,
                    prompt: "",
                    required: true,
                    isSecure: field.name.lowercased().contains("password"),
                    imageData: nil,
                    imageURL: nil
                )
            )
        }

        return fields
    }

    var challengeTitle: String {
        if let title = challenge?.dataForm?.title, !title.isEmpty {
            return title
        }

        return L10n.Registration.Challenge.title
    }

    var challengeInstructions: [String] {
        challenge?.instructions ?? []
    }

    var fallbackURL: URL? {
        if let fallbackURL = challenge?.fallbackURL, let url = URL(string: fallbackURL) {
            return url
        }

        return challenge?.dataForm?.fields
            .first { $0.variable == "captcha-fallback-url" }
            .flatMap { $0.values.first }
            .flatMap { URL(string: $0) }
    }

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        availableServers = [
            .init(serverId: "another.im", name: "another.im"),
            .init(serverId: "conversations.im", name: "conversations.im"),
            Self.customServerSentinel
        ]
        selectedServer = availableServers.first
    }

    func register() async {
        guard let bareJid = makeBareJid() else {
            errorText = RegistrationFlowFailure.invalidAccount.localizedText
            return
        }

        guard password == confirmPassword else {
            confirmPasswordError = L10n.Registration.ConfirmPassword.error
            return
        }

        resetFlowState()
        isLoading = true
        await Task.yield()

        do {
            guard case .unlocked(let runtime) = appEnv.runtime else {
                throw RegistrationFlowFailure.connectionFailed
            }

            let client = try appEnv.bootstrapClientFactory.makeRegistrationClient(
                bareJid: bareJid,
                password: password
            )
            activeClient = client

            let approvedCerts = try await Self.runRegistration(
                client,
                approveCertificate: { [weak self] challenge in
                    guard let self else { return false }
                    return await self.requestCertificateApproval(challenge)
                },
                requestChallengeValues: { [weak self] challenge in
                    guard let self else { return nil }
                    return await self.requestChallengeValues(challenge)
                }
            )

            activeClient = nil
            _ = try await runtime.saveAccountAndStartClient(
                bareJid: bareJid,
                password: password,
                approvedCerts: approvedCerts
            )
            await appEnv.refreshAppState()
            isLoading = false
        } catch is CancellationError {
            stopLoadingAfterCancel()
        } catch let failure as RegistrationFlowFailure {
            activeClient = nil
            clearContinuations()
            guard !didCancel else { return }

            if failure == .challengeRejected {
                challengeErrorText = failure.localizedText
                challenge = nil
                challengeValues.removeAll()
                await register()
            } else {
                challenge = nil
                challengeValues.removeAll()
                errorText = failure.localizedText
                isLoading = false
            }
        } catch {
            activeClient = nil
            clearContinuations()
            guard !didCancel else { return }
            challenge = nil
            challengeValues.removeAll()
            errorText = RegistrationFlowFailure.unknown.localizedText
            isLoading = false
        }
    }

    func submitChallenge() {
        guard isChallengeInputValid else { return }
        isLoading = true
        challengeErrorText = nil
        challengeContinuation?.resume(returning: challengeValues)
        challengeContinuation = nil
    }

    func approveCertificate() {
        certificatePrompt = nil
        certificateContinuation?.resume(returning: true)
        certificateContinuation = nil
    }

    func rejectCertificate() {
        certificatePrompt = nil
        certificateContinuation?.resume(returning: false)
        certificateContinuation = nil
    }

    func cancel() async {
        didCancel = true
        clearContinuations()
        await activeClient?.dispatch(.disconnect)
        activeClient = nil
        isLoading = false
    }

    func validateCustomServer() {
        customServerError = Self.validateCustomServer(customServer)
    }

    func validateUsername() {
        usernameError = Self.validateUsername(username)
    }

    func validatePassword() {
        passwordError = Self.validatePassword(password)
        validateConfirmPassword()
    }

    func validateConfirmPassword() {
        confirmPasswordError = Self.validateConfirmPassword(password, confirmPassword)
    }
}

private extension RegistrationViewModel {
    static let customServerSentinel = RegistrationServer(
        serverId: "custom",
        name: L10n.Registration.Server.manual
    )

    nonisolated static func runRegistration(
        _ client: XMPPClientProto,
        approveCertificate: @escaping @MainActor (ClientCertificateTrustChallenge) async -> Bool,
        requestChallengeValues: @escaping @MainActor (RegistrationChallenge) async -> [String: String]?
    ) async throws -> [ApprovedCertificate] {
        var approvedCerts: [ApprovedCertificate] = []
        let events = await client.events

        await client.dispatch(.connect)

        for await event in events {
            switch event {
            case .connection(.online), .registration(.succeeded):
                await client.dispatch(.disconnect)
                return approvedCerts

            case let .connection(.failed(reason)), let .connection(.disconnected(reason)):
                await client.dispatch(.disconnect)
                throw RegistrationFlowFailure(reason: reason)

            case let .registration(.challengeReceived(challenge)):
                guard let values = await requestChallengeValues(challenge) else {
                    await client.dispatch(.disconnect)
                    throw CancellationError()
                }
                await client.dispatch(.registration(.submit(.init(singleValues: values))))

            case let .registration(.failed(reason)):
                await client.dispatch(.disconnect)
                throw RegistrationFlowFailure(reason: reason)

            case let .security(.certificateTrustApprovalRequested(challenge)):
                let approved = await approveCertificate(challenge)
                if approved {
                    approvedCerts.append(ApprovedCertificate(challenge))
                    await client.dispatch(.security(.approveTemporaryCertificate(challengeId: challenge.id)))
                } else {
                    await client.dispatch(.security(.rejectCertificate(challengeId: challenge.id)))
                    throw RegistrationFlowFailure.certificateRejected
                }

            case .security(.certificateTrustDecisionFailed):
                await client.dispatch(.disconnect)
                throw RegistrationFlowFailure.certificateApprovalFailed

            default:
                break
            }
        }

        await client.dispatch(.disconnect)
        throw RegistrationFlowFailure.streamClosed
    }

    func requestCertificateApproval(_ challenge: ClientCertificateTrustChallenge) async -> Bool {
        certificateContinuation?.resume(returning: false)
        certificatePrompt = CertificateApprovalPrompt(challenge)

        return await withCheckedContinuation { continuation in
            certificateContinuation = continuation
        }
    }

    func requestChallengeValues(_ challenge: RegistrationChallenge) async -> [String: String]? {
        challengeContinuation?.resume(returning: nil)
        self.challenge = challenge
        challengeValues = initialValues(from: challenge)
        isLoading = false

        return await withCheckedContinuation { continuation in
            challengeContinuation = continuation
        }
    }

    func resetFlowState() {
        didCancel = false
        errorText = nil
        certificatePrompt = nil
        challenge = nil
        challengeValues.removeAll()
        clearContinuations()
    }

    func stopLoadingAfterCancel() {
        activeClient = nil
        certificatePrompt = nil
        isLoading = false
    }

    func clearContinuations() {
        certificateContinuation?.resume(returning: false)
        certificateContinuation = nil
        challengeContinuation?.resume(returning: nil)
        challengeContinuation = nil
    }

    func makeBareJid() -> BareJID? {
        let trimmedServer = serverHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty, !trimmedUsername.isEmpty else { return nil }
        guard !trimmedServer.contains("@"), !trimmedUsername.contains("@") else { return nil }
        let bareJid = try? BareJID("\(trimmedUsername)@\(trimmedServer)")
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
    }

    var serverHost: String {
        isManualServer ? customServer : selectedServer?.name ?? ""
    }

    func initialValues(from challenge: RegistrationChallenge) -> [String: String] {
        var values: [String: String] = [:]

        for field in challenge.dataForm?.fields ?? [] {
            guard let variable = field.variable else { continue }
            values[variable] = field.values.first ?? field.options.first?.value ?? ""
        }

        values["username"] = username.trimmingCharacters(in: .whitespacesAndNewlines)
        values["password"] = password

        for field in challenge.legacyFields {
            values[field.name] = field.value ?? values[field.name] ?? ""
        }

        return values
    }

    static func shouldShow(_ field: DataFormField) -> Bool {
        guard let variable = field.variable else { return false }
        guard field.effectiveType != .fixed, field.effectiveType != .hidden else { return false }
        return variable != "username" && variable != "password" && variable != "captcha-fallback-url"
    }

    static func imageData(for field: DataFormField, in challenge: RegistrationChallenge) -> Data? {
        field.media
            .flatMap(\.uris)
            .first { $0.type.hasPrefix("image/") && $0.uri.lowercased().hasPrefix("cid:") }
            .flatMap { challenge.bitsOfBinaryData(forURI: $0.uri)?.data }
    }

    static func imageURL(for field: DataFormField) -> URL? {
        field.media
            .flatMap(\.uris)
            .first { uri in
                uri.type.hasPrefix("image/")
                    && (uri.uri.lowercased().hasPrefix("http://") || uri.uri.lowercased().hasPrefix("https://"))
            }
            .flatMap { URL(string: $0.uri) }
    }

    static func validateCustomServer(_ server: String) -> String? {
        let string = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }

        let pattern = #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}(?::\d{1,5})?$"#
        guard string.range(of: pattern, options: .regularExpression) != nil else {
            return L10n.Registration.ManualServer.Error.invalid
        }

        return nil
    }

    static func validateUsername(_ username: String) -> String? {
        let string = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }
        guard string.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil else {
            return L10n.Registration.Username.Error.symbols
        }
        return nil
    }

    static func validatePassword(_ password: String) -> String? {
        guard !password.isEmpty else { return nil }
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
        guard !errors.isEmpty else { return nil }

        errors.insert(L10n.Registration.Password.Error.Validation.title, at: 0)
        return errors.joined()
    }

    static func validateConfirmPassword(_ password: String, _ confirmPassword: String) -> String? {
        guard !confirmPassword.isEmpty else { return nil }
        return password == confirmPassword ? nil : L10n.Registration.ConfirmPassword.error
    }
}

struct RegistrationServer: Equatable, Hashable, Identifiable, UniversalInputSelectionElement {
    let serverId: String
    let name: String

    var id: String {
        serverId
    }

    var text: String? {
        name
    }

    var icon: Image? {
        nil
    }
}

struct RegistrationChallengeField: Identifiable {
    let id: String
    let title: String
    let prompt: String
    let required: Bool
    let isSecure: Bool
    let imageData: Data?
    let imageURL: URL?
}

private enum RegistrationFlowFailure: Error, Equatable {
    case invalidAccount
    case registrationUnavailable
    case usernameTaken
    case tooManyRequests
    case challengeRejected
    case certificateRejected
    case certificateApprovalFailed
    case connectionFailed
    case streamClosed
    case unknown

    var localizedText: String {
        switch self {
        case .invalidAccount:
            L10n.Registration.Error.invalidUsername

        case .registrationUnavailable:
            L10n.Registration.Error.registrationUnavailable

        case .usernameTaken:
            L10n.Registration.Error.usernameTaken

        case .tooManyRequests:
            L10n.Registration.Error.tooManyRequests

        case .challengeRejected:
            L10n.Registration.Error.challengeRejected

        case .certificateRejected:
            L10n.Auth.Error.certificateRejected

        case .certificateApprovalFailed:
            L10n.Auth.Error.certificateApprovalFailed

        case .connectionFailed:
            L10n.Auth.Error.connectionFailed

        case .streamClosed:
            L10n.Auth.Error.streamClosed

        case .unknown:
            L10n.Registration.Error.unknown
        }
    }

    init(reason: String) {
        let reason = reason.lowercased()

        if reason.contains("conflict") || reason.contains("already") || reason.contains("exists") {
            self = .usernameTaken
        } else if reason.contains("not-acceptable") || reason.contains("bad-request") || reason.contains("captcha") || reason.contains("missingrequiredfield") {
            self = .challengeRejected
        } else if reason.contains("policy-violation") || reason.contains("resource-constraint") || reason.contains("too many") || reason.contains("too-many") {
            self = .tooManyRequests
        } else if reason.contains("service-unavailable") || reason.contains("registrationparseerror") || reason.contains("noregistrationfields") {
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
