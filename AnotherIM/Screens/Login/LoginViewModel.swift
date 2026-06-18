import another_xmpp
import SwiftUI

enum LoginPhase: Equatable {
    case idle
    case startLogin
    case certApprovalRequested(another_xmpp.ClientCertificateTrustChallenge)
    case error(String)
}

@MainActor final class LoginViewModel: ObservableObject {
    @Published var jidText = ""
    @Published var password = ""
    @Published private(set) var loginPhase: LoginPhase = .idle

    private let appEnv: AppEnvironment

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    var isInputValid: Bool {
        Self.makeBareJid(from: jidText) != nil && !password.isEmpty
    }

    var isLoading: Bool {
        loginPhase != .idle
    }
}

extension LoginViewModel {
    func approveCert() async {}
    func rejectCert() async {}
    func tryLogin() async {}
    func reset() {}
}

private extension LoginViewModel {
    static func makeBareJid(from text: String) -> BareJID? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareJid = try? BareJID(trimmedText)
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
    }
}

// @MainActor
// final class LoginViewModel: ObservableObject, @unchecked Sendable {
//     @Published var jidText = ""
//     @Published var password = ""
//     @Published var errorText: String?
//     @Published var certificatePrompt: CertificateApprovalPrompt?
//     @Published private(set) var isLoading = false
//
//     private let appEnv: AppEnvironment
//     private var certificateContinuation: CheckedContinuation<Bool, Never>?
//     private var pendingCertificateChallenge: ClientCertificateTrustChallenge?
//
//
//     init(appEnv: AppEnvironment) {
//         self.appEnv = appEnv
//     }
//
//     func login() async {
//         guard let bareJid = Self.makeBareJid(from: jidText), !password.isEmpty else {
//             return
//         }
//
//         let password = password
//
//         errorText = nil
//         certificatePrompt = nil
//         pendingCertificateChallenge = nil
//         certificateContinuation = nil
//         isLoading = true
//
//         await Task.yield()
//
//         do {
//             guard case .unlocked(let runtime) = appEnv.runtime else {
//                 throw AuthFlowFailure.connectionFailed
//             }
//
//             let client = try appEnv.bootstrapClientFactory.makeLoginClient(
//                 bareJid: bareJid,
//                 password: password
//             )
//             let approvedCerts = try await Self.authenticate(
//                 client,
//                 approveCertificate: { [weak self] challenge in
//                     guard let self else { return false }
//                     return await self.requestCertificateApproval(challenge)
//                 }
//             )
//
//             _ = try await runtime.saveAccountAndStartClient(
//                 bareJid: bareJid,
//                 password: password,
//                 approvedCerts: approvedCerts
//             )
//
//             await appEnv.refreshAppState()
//             isLoading = false
//         } catch let failure as AuthFlowFailure {
//             clearCertificatePrompt()
//             errorText = failure.localizedText
//             isLoading = false
//         } catch {
//             clearCertificatePrompt()
//             errorText = L10n.Auth.Error.unknown
//             isLoading = false
//         }
//     }
//
//     func approveCertificate() {
//         certificatePrompt = nil
//         pendingCertificateChallenge = nil
//         certificateContinuation?.resume(returning: true)
//         certificateContinuation = nil
//     }
//
//     func rejectCertificate() {
//         certificatePrompt = nil
//         pendingCertificateChallenge = nil
//         certificateContinuation?.resume(returning: false)
//         certificateContinuation = nil
//     }
// }
//
// private extension LoginViewModel {
//     nonisolated static func authenticate(
//         _ client: XMPPClientProto,
//         approveCertificate: @escaping @MainActor (ClientCertificateTrustChallenge) async -> Bool
//     ) async throws -> [ApprovedCertificate] {
//         var approvedCerts: [ApprovedCertificate] = []
//         let events = await client.events
//
//         await client.dispatch(.connect)
//
//         for await event in events {
//             switch event {
//             case .connection(.online):
//                 await client.dispatch(.disconnect)
//                 return approvedCerts
//
//             case let .connection(.failed(reason)):
//                 await client.dispatch(.disconnect)
//                 throw AuthFlowFailure(reason: reason)
//
//             case let .connection(.disconnected(reason)):
//                 await client.dispatch(.disconnect)
//                 throw AuthFlowFailure(reason: reason)
//
//             case let .security(.certificateTrustApprovalRequested(challenge)):
//                 let approved = await approveCertificate(challenge)
//
//                 if approved {
//                     approvedCerts.append(ApprovedCertificate(challenge))
//                     await client.dispatch(
//                         .security(.approveTemporaryCertificate(challengeId: challenge.id))
//                     )
//                 } else {
//                     await client.dispatch(
//                         .security(.rejectCertificate(challengeId: challenge.id))
//                     )
//                     throw AuthFlowFailure.certificateRejected
//                 }
//
//             case .security(.certificateTrustDecisionFailed):
//                 await client.dispatch(.disconnect)
//                 throw AuthFlowFailure.certificateApprovalFailed
//
//             default:
//                 break
//             }
//         }
//
//         await client.dispatch(.disconnect)
//         throw AuthFlowFailure.streamClosed
//     }
//
//     func requestCertificateApproval(_ challenge: ClientCertificateTrustChallenge) async -> Bool {
//         certificateContinuation?.resume(returning: false)
//         pendingCertificateChallenge = challenge
//         certificatePrompt = CertificateApprovalPrompt(challenge)
//
//         return await withCheckedContinuation { continuation in
//             certificateContinuation = continuation
//         }
//     }
//
//     func clearCertificatePrompt() {
//         certificatePrompt = nil
//         pendingCertificateChallenge = nil
//         certificateContinuation?.resume(returning: false)
//         certificateContinuation = nil
//     }
//
// }
