import another_xmpp
import SwiftUI

@MainActor
final class RegistrationViewModel: ObservableObject {
    @Published var serverText = ""
    @Published var username = ""
    @Published var password = ""
    @Published var confirmation = ""
    @Published var challengeValues: [String: String] = [:]
    @Published var errorText: String?
    @Published var certificatePrompt: CertificateApprovalPrompt?
    @Published private(set) var challenge: RegistrationChallenge?
    @Published private(set) var isLoading = false

    private let services: AppServices
    private var activeClient: XMPPClientProto?
    private var approvedCertificates: [ApprovedCertificate] = []
    private var eventTask: Task<Void, Never>?
    private var pendingCertificateChallenge: ClientCertificateTrustChallenge?
    private var isFinished = false

    var isInitialInputValid: Bool {
        makeBareJid() != nil && !password.isEmpty && password == confirmation
    }

    var isChallengeInputValid: Bool {
        guard challenge != nil else { return false }

        for field in dataFormFields where field.required {
            guard let variable = field.variable else { continue }
            if challengeValues[variable, default: ""].isEmpty {
                return false
            }
        }

        for field in legacyFields where challengeValues[field.name, default: ""].isEmpty {
            return false
        }

        return true
    }

    var dataFormFields: [DataFormField] {
        challenge?.dataForm?.fields.filter(Self.shouldShowDataFormField) ?? []
    }

    var legacyFields: [LegacyRegistrationField] {
        challenge?.legacyFields.filter(Self.shouldShowLegacyField) ?? []
    }

    var challengeTitle: String? {
        challenge?.dataForm?.title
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

    init(services: AppServices) {
        self.services = services
    }

    func register() async {
        await register(keepingError: false)
    }

    private func register(keepingError: Bool) async {
        let savedErrorText = errorText
        let trimmedServer = serverText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedServer.isEmpty, !trimmedServer.contains("@") else {
            errorText = RegistrationFlowFailure.invalidServer.localizedText
            return
        }

        guard !trimmedUsername.isEmpty, !trimmedUsername.contains("@") else {
            errorText = RegistrationFlowFailure.invalidUsername.localizedText
            return
        }

        guard let bareJid = makeBareJid(), let localpart = bareJid.localpart else {
            errorText = RegistrationFlowFailure.invalidUsername.localizedText
            return
        }

        guard password == confirmation else {
            errorText = RegistrationFlowFailure.passwordMismatch.localizedText
            return
        }

        resetTransientState()
        if keepingError {
            errorText = savedErrorText
        }
        isLoading = true
        do {
            let client = try services.makeRegistrationClient(
                bareJid: bareJid,
                username: localpart.rawValue,
                password: password
            )
            activeClient = client
            startEventLoop(client: client, bareJid: bareJid)
            await client.dispatch(.connect)
        } catch let failure as RegistrationFlowFailure {
            await fail(failure)
        } catch {
            await fail(.unknown)
        }
    }

    func submitChallenge() async {
        guard activeClient != nil, isChallengeInputValid else {
            return
        }

        isLoading = true
        await activeClient?.dispatch(
            .registration(.submit(.init(singleValues: challengeValues)))
        )
    }

    func approveCertificate() async {
        guard let challenge = pendingCertificateChallenge else { return }
        approvedCertificates.append(ApprovedCertificate(challenge))
        certificatePrompt = nil
        await activeClient?.dispatch(
            .security(.approveTemporaryCertificate(challengeId: challenge.id))
        )
    }

    func rejectCertificate() async {
        guard let challenge = pendingCertificateChallenge else { return }
        certificatePrompt = nil
        await activeClient?.dispatch(
            .security(.rejectCertificate(challengeId: challenge.id))
        )
    }

    func cancel() async {
        isFinished = true
        eventTask?.cancel()
        eventTask = nil
        await disconnectActiveClient()
        isLoading = false
    }

    private func startEventLoop(client: XMPPClientProto, bareJid: BareJID) {
        eventTask?.cancel()
        eventTask = Task {
            let events = await client.events

            for await event in events {
                if Task.isCancelled {
                    return
                }

                await handle(event, client: client, bareJid: bareJid)

                if isFinished {
                    return
                }
            }

            if !Task.isCancelled && !isFinished {
                await fail(.streamClosed)
            }
        }
    }

    private func handle(_ event: ClientEvent, client: XMPPClientProto, bareJid: BareJID) async {
        switch event {
        case .connection(.online):
            await complete(client: client, bareJid: bareJid)

        case let .connection(.failed(reason)):
            await fail(RegistrationFlowFailure(reason: reason))

        case let .connection(.disconnected(reason)):
            await fail(RegistrationFlowFailure(reason: reason))

        case let .registration(.challengeReceived(challenge)):
            self.challenge = challenge
            challengeValues = initialValues(from: challenge)
            isLoading = false

        case .registration(.succeeded):
            await complete(client: client, bareJid: bareJid)

        case let .registration(.failed(reason)):
            let failure = RegistrationFlowFailure(reason: reason)

            if reason.lowercased().contains("captcha") {
                await retryChallenge(after: .challengeRejected)
            } else {
                await fail(failure)
            }

        case let .security(.certificateTrustApprovalRequested(challenge)):
            pendingCertificateChallenge = challenge
            certificatePrompt = CertificateApprovalPrompt(challenge)

        case let .security(.certificateTrustDecisionApplied(challengeId, approved)):
            guard challengeId == pendingCertificateChallenge?.id else { break }
            pendingCertificateChallenge = nil
            if !approved {
                await fail(.certificateRejected)
            }

        case .security(.certificateTrustDecisionFailed):
            await fail(.certificateApprovalFailed)

        default:
            break
        }
    }

    private func complete(client: XMPPClientProto, bareJid: BareJID) async {
        guard !isFinished else { return }
        isFinished = true
        eventTask = nil
        await client.dispatch(.disconnect)
        activeClient = nil

        do {
            try await services.completeRegistration(
                bareJid: bareJid,
                password: password,
                approvedCertificates: approvedCertificates
            )
            isLoading = false
        } catch {
            errorText = RegistrationFlowFailure.unknown.localizedText
            isLoading = false
        }
    }

    private func fail(_ failure: RegistrationFlowFailure) async {
        guard !isFinished else { return }
        isFinished = true
        eventTask = nil
        await disconnectActiveClient()
        errorText = failure.localizedText
        isLoading = false
    }

    private func retryChallenge(after failure: RegistrationFlowFailure) async {
        let message = failure.localizedText
        isFinished = true
        eventTask = nil
        await disconnectActiveClient()
        challenge = nil
        challengeValues.removeAll()
        errorText = message
        isLoading = true

        Task { [weak self] in
            await self?.register(keepingError: true)
        }
    }

    private func disconnectActiveClient() async {
        await activeClient?.dispatch(.disconnect)
        activeClient = nil
        pendingCertificateChallenge = nil
        certificatePrompt = nil
    }

    private func resetTransientState() {
        eventTask?.cancel()
        eventTask = nil
        isFinished = false
        errorText = nil
        certificatePrompt = nil
        pendingCertificateChallenge = nil
        approvedCertificates.removeAll()
        challenge = nil
        challengeValues.removeAll()
    }

    private func makeBareJid() -> BareJID? {
        let trimmedServer = serverText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty, !trimmedUsername.isEmpty else { return nil }
        guard !trimmedServer.contains("@"), !trimmedUsername.contains("@") else { return nil }
        let bareJid = try? BareJID("\(trimmedUsername)@\(trimmedServer)")
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
    }

    func imageData(for field: DataFormField) -> Data? {
        guard let challenge else { return nil }

        return field.media
            .flatMap(\.uris)
            .first { $0.type.hasPrefix("image/") && $0.uri.lowercased().hasPrefix("cid:") }
            .flatMap { challenge.bitsOfBinaryData(forURI: $0.uri)?.data }
    }

    func imageURL(for field: DataFormField) -> URL? {
        field.media
            .flatMap(\.uris)
            .first { uri in
                uri.type.hasPrefix("image/") &&
                    (uri.uri.lowercased().hasPrefix("http://") || uri.uri.lowercased().hasPrefix("https://"))
            }
            .flatMap { URL(string: $0.uri) }
    }

    private func initialValues(from challenge: RegistrationChallenge) -> [String: String] {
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

    private static func shouldShowDataFormField(_ field: DataFormField) -> Bool {
        guard let variable = field.variable else { return false }
        guard field.effectiveType != .fixed, field.effectiveType != .hidden else { return false }
        return variable != "username" &&
            variable != "password" &&
            variable != "captcha-fallback-url"
    }

    private static func shouldShowLegacyField(_ field: LegacyRegistrationField) -> Bool {
        field.name != "username" && field.name != "password"
    }
}
