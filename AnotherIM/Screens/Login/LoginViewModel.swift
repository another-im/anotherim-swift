import another_xmpp
import SwiftUI

// MARK: - Enums
enum LoginPhase: Equatable {
    case idle
    case startLogin
    case certApprovalRequested(another_xmpp.ClientCertificateTrustChallenge)
    case error(String)
}

enum LoginError: Error, Equatable {
    case invalidCredentials
    case certificateRejected
    case connectionFailed
    case certificateApprovalFailed
    case streamClosed
    case unknown

    var localizedText: String {
        switch self {
        case .invalidCredentials:
            L10n.Login.Error.invalidCredentials

        case .certificateRejected:
            L10n.Login.Error.certificateRejected

        case .connectionFailed:
            L10n.Login.Error.connectionFailed

        case .certificateApprovalFailed:
            L10n.Login.Error.certificateApprovalFailed

        case .streamClosed:
            L10n.Login.Error.streamClosed

        case .unknown:
            L10n.Login.Error.unknown
        }
    }

    init(reason: String) {
        let normalizedReason = reason.lowercased()
        if normalizedReason.contains("not-authorized") || normalizedReason.contains("invalid username or password") {
            self = .invalidCredentials
        } else if normalizedReason.contains("certificate rejected") {
            self = .certificateRejected
        } else if normalizedReason.contains("connectionunavailable") || normalizedReason.contains("connection unavailable") {
            self = .connectionFailed
        } else {
            self = .unknown
        }
    }
}

// MARK: - Model
@MainActor final class LoginViewModel: ObservableObject {
    @Published var jidText = ""
    @Published var password = ""
    @Published private(set) var loginPhase: LoginPhase = .idle

    private let appEnv: AppEnvironment
    private let worker: LoginWorker

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        worker = LoginWorker(runtime: appEnv.clients)
    }

    var isInputValid: Bool {
        Self.makeBareJid(from: jidText) != nil && !password.isEmpty
    }

    var isLoading: Bool {
        switch loginPhase {
        case .startLogin, .certApprovalRequested: true
        case .idle, .error: false
        }
    }

    func tryLogin() async {
        guard let bareJid = Self.makeBareJid(from: jidText), !password.isEmpty else {
            loginPhase = .error(L10n.Login.Error.invalidCredentials)
            return
        }
        guard let store = appEnv.store else {
            loginPhase = .error(L10n.Login.Error.unknown)
            return
        }

        loginPhase = .startLogin
        do {
            let ctx = try appEnv.clientsContext()
            try await worker.tryLogin(
                bareJid: bareJid,
                password: password,
                store: store,
                ctx: ctx
            ) { [weak self] phase in
                self?.loginPhase = phase
            }
            await appEnv.refreshAppState()
            loginPhase = .idle
            await worker.reset()
        } catch let failure as LoginError {
            loginPhase = .error(failure.localizedText)
            await worker.reset()
        } catch {
            loginPhase = .error(LoginError.unknown.localizedText)
            await worker.reset()
        }
    }

    func approveCert() async {
        await worker.finishCertChallenge(approved: true)
    }

    func rejectCert() async {
        await worker.finishCertChallenge(approved: false)
    }

    func reset() async {
        await worker.reset()
        loginPhase = .idle
    }

    static func makeBareJid(from text: String) -> BareJID? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareJid = try? BareJID(trimmedText)
        guard bareJid?.localpart != nil else { return nil }
        return bareJid
    }
}

// MARK: - Worker
private final actor LoginWorker {
    private let runtime: ClientsRuntime
    private var client: XMPPClientProto?
    private var certificateContinuation: CheckedContinuation<Bool, Never>?

    init(runtime: ClientsRuntime) {
        self.runtime = runtime
    }

    func tryLogin(
        bareJid: BareJID,
        password: String,
        store: AccountsStore,
        ctx: ClientsRuntimeContext,
        setPhase: @escaping @MainActor @Sendable (LoginPhase) -> Void
    ) async throws {
        resetCertificate(false)
        let client = try await runtime.makeLoginClient(bareJid: bareJid, password: password, ctx: ctx)
        self.client = client

        let trustedCertificateFingerprints = try await authenticate(client: client, setPhase: setPhase)
        _ = try await runtime.saveAccountAndStartClient(
            bareJid: bareJid,
            password: password,
            store: store,
            ctx: ctx,
            trustedFingerprints: trustedCertificateFingerprints
        )
        self.client = nil
    }

    func finishCertChallenge(approved: Bool) {
        resetCertificate(approved)
    }

    func reset() async {
        resetCertificate(false)
        await client?.dispatch(.disconnect)
        client = nil
    }

    // MARK: private part
    func authenticate(client: XMPPClientProto, setPhase: @escaping @MainActor @Sendable (LoginPhase) -> Void) async throws -> Set<String> {
        var approvedFingerprints = Set<String>()
        var isWaitingForDisconnectAfterOnline = false
        let events = await client.events

        await client.dispatch(.connect)

        for await event in events {
            try Task.checkCancellation()
            switch event {
            case .connection(.online):
                isWaitingForDisconnectAfterOnline = true
                await client.dispatch(.disconnect)

            case let .connection(.failed(reason)):
                await client.dispatch(.disconnect)
                throw LoginError(reason: reason)

            case let .connection(.disconnected(reason)):
                guard !isWaitingForDisconnectAfterOnline else {
                    return approvedFingerprints
                }
                throw LoginError(reason: reason)

            case let .security(.certificateTrustApprovalRequested(challenge)):
                await setPhase(.certApprovalRequested(challenge))

                let approved = await waitCertificateDecision()

                if approved {
                    await setPhase(.startLogin)
                    approvedFingerprints.insert(challenge.fingerprintSHA256)
                    await client.dispatch(
                        .security(.approveTemporaryCertificate(challengeId: challenge.id))
                    )
                } else {
                    await client.dispatch(
                        .security(.rejectCertificate(challengeId: challenge.id))
                    )
                    throw LoginError.certificateRejected
                }

            case .security(.certificateTrustDecisionFailed):
                await client.dispatch(.disconnect)
                throw LoginError.certificateApprovalFailed

            default:
                break
            }
        }

        await client.dispatch(.disconnect)
        throw LoginError.streamClosed
    }

    private func waitCertificateDecision() async -> Bool {
        resetCertificate(false)

        return await withCheckedContinuation { continuation in
            certificateContinuation = continuation
        }
    }

    private func resetCertificate(_ approved: Bool) {
        certificateContinuation?.resume(returning: approved)
        certificateContinuation = nil
    }
}
