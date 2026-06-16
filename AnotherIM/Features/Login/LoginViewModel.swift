import another_xmpp
import SwiftUI

@MainActor
final class LoginViewModel: ObservableObject {
    @Published var jidText = ""
    @Published var password = ""
    @Published var errorText: String?
    @Published var certificatePrompt: CertificateApprovalPrompt?
    @Published private(set) var isLoading = false

    private let services: AppServices
    private var activeClient: XMPPClientProto?
    private var approvedCertificates: [ApprovedCertificate] = []
    private var pendingCertificateChallenge: ClientCertificateTrustChallenge?

    var isInputValid: Bool {
        Self.makeBareJid(from: jidText) != nil && !password.isEmpty
    }

    init(services: AppServices) {
        self.services = services
    }

    func login() async {
        guard let bareJid = Self.makeBareJid(from: jidText), !password.isEmpty else {
            return
        }

        errorText = nil
        certificatePrompt = nil
        pendingCertificateChallenge = nil
        approvedCertificates.removeAll()
        isLoading = true

        do {
            let client = try services.makeLoginClient(bareJid: bareJid, password: password)
            activeClient = client
            try await authenticate(client)
            activeClient = nil
            try await services.completeLogin(
                bareJid: bareJid,
                password: password,
                approvedCertificates: approvedCertificates
            )
            isLoading = false
        } catch let failure as AuthFlowFailure {
            await disconnectActiveClient()
            errorText = failure.localizedText
            isLoading = false
        } catch {
            await disconnectActiveClient()
            errorText = L10n.Auth.Error.unknown
            isLoading = false
        }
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

    private func authenticate(_ client: XMPPClientProto) async throws {
        let events = await client.events

        await client.dispatch(.connect)

        for await event in events {
            switch event {
            case .connection(.online):
                await client.dispatch(.disconnect)
                return

            case let .connection(.failed(reason)):
                await client.dispatch(.disconnect)
                throw AuthFlowFailure(reason: reason)

            case let .connection(.disconnected(reason)):
                await client.dispatch(.disconnect)
                throw AuthFlowFailure(reason: reason)

            case let .security(.certificateTrustApprovalRequested(challenge)):
                pendingCertificateChallenge = challenge
                certificatePrompt = CertificateApprovalPrompt(challenge)

            case let .security(.certificateTrustDecisionApplied(challengeId, approved)):
                guard challengeId == pendingCertificateChallenge?.id else { break }
                pendingCertificateChallenge = nil
                if !approved {
                    throw AuthFlowFailure.certificateRejected
                }

            case .security(.certificateTrustDecisionFailed):
                throw AuthFlowFailure.certificateApprovalFailed

            default:
                break
            }
        }

        await client.dispatch(.disconnect)
        throw AuthFlowFailure.streamClosed
    }

    private func disconnectActiveClient() async {
        await activeClient?.dispatch(.disconnect)
        activeClient = nil
        pendingCertificateChallenge = nil
        certificatePrompt = nil
    }

    private static func makeBareJid(from text: String) -> BareJID? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareJid = try? BareJID(trimmedText)
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
    }
}
