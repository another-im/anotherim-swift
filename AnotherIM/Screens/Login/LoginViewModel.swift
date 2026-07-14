import AnotherXMPPC
import Foundation
import SwiftUI

// MARK: - Enums
enum LoginPhase: Equatable {
    case idle
    case startLogin
    case certApprovalRequested(CertificateChallenge)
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

    init(error: XMPPError) {
        if error.saslCondition == Int32(AXC_SASL_ERROR_NOT_AUTHORIZED.rawValue) {
            self = .invalidCredentials
        } else if error.code == Int32(AXC_ERROR_CERTIFICATE_REJECTED.rawValue) {
            self = .certificateRejected
        } else if error.category == Int32(AXC_ERROR_CATEGORY_TRANSPORT.rawValue) {
            self = .connectionFailed
        } else {
            self = .unknown
        }
    }
}

// MARK: - Model
@MainActor
final class LoginViewModel: ObservableObject {
    @Published var jidText = ""
    @Published var password = ""
    @Published private(set) var loginPhase: LoginPhase = .idle

    private let appEnv: AppEnvironment
    private let worker: LoginWorker

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        worker = LoginWorker()
    }

    var isInputValid: Bool {
        Self.makeBareJID(from: jidText) != nil && !password.isEmpty
    }

    var isLoading: Bool {
        switch loginPhase {
        case .startLogin, .certApprovalRequested:
            true
        case .idle, .error:
            false
        }
    }

    func tryLogin() async {
        guard let bareJID = Self.makeBareJID(from: jidText), !password.isEmpty else {
            loginPhase = .error(LoginError.invalidCredentials.localizedText)
            return
        }

        loginPhase = .startLogin
        do {
            let runtime = try appEnv.xmppRuntime()
            let applicationSupportURL = try appEnv.vault.applicationSupportURL
            let result = try await worker.authenticate(
                bareJID: bareJID,
                password: password,
                runtime: runtime,
                applicationSupportURL: applicationSupportURL
            ) { [weak self] phase in
                self?.loginPhase = phase
            }
            try await appEnv.saveAndStartAccount(
                result.account,
                provisionalClientID: result.clientID
            )
            await worker.forgetProvisionalClient()
            loginPhase = .idle
        } catch let error as LoginError {
            loginPhase = .error(error.localizedText)
            await worker.reset()
        } catch let error as XMPPError {
            loginPhase = .error(LoginError(error: error).localizedText)
            await worker.reset()
        } catch {
            loginPhase = .error(LoginError.unknown.localizedText)
            await worker.reset()
        }
    }

    func approveCert() async {
        await worker.finishCertificateChallenge(approved: true)
    }

    func rejectCert() async {
        await worker.finishCertificateChallenge(approved: false)
    }

    func reset() async {
        await worker.reset()
        loginPhase = .idle
    }

    static func makeBareJID(from text: String) -> BareJID? {
        guard let jid = try? BareJID(text), jid.localpart != nil else { return nil }
        return jid
    }
}

private actor LoginWorker {
    struct Result: Sendable {
        let account: AccountRecord
        let clientID: XMPPClientID
    }

    private var runtime: XMPPRuntime?
    private var provisionalAccount: AccountRecord?
    private var provisionalClientID: XMPPClientID?
    private var applicationSupportURL: URL?
    private var certificateContinuation: CheckedContinuation<Bool, Never>?

    func authenticate(
        bareJID: BareJID,
        password: String,
        runtime: XMPPRuntime,
        applicationSupportURL: URL,
        setPhase: @escaping @MainActor @Sendable (LoginPhase) -> Void
    ) async throws -> Result {
        await reset()

        let account = try AccountRecord.provisional(bareJID: bareJID, password: password)
        let clientID = try await runtime.addLoginClient(
            account,
            applicationSupportURL: applicationSupportURL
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
            case .sessionReady:
                return Result(account: account, clientID: clientID)

            case .certificateChallenge(let challenge):
                let approved = await requestCertificateDecision(
                    challenge: challenge,
                    setPhase: setPhase
                )
                if approved {
                    await setPhase(.startLogin)
                    _ = try await runtime.approveCertificate(challenge, for: clientID)
                } else {
                    _ = try? await runtime.rejectCertificate(challenge, for: clientID)
                    throw LoginError.certificateRejected
                }

            case .saslFailed(let error), .error(let error):
                throw LoginError(error: error)

            case .actionResult(let result):
                if let error = result.error {
                    throw LoginError(error: error)
                }
                if result.status == .failed || result.status == .cancelled {
                    throw LoginError.streamClosed
                }

            case .disconnected(let error):
                if let error {
                    throw LoginError(error: error)
                }
                throw LoginError.streamClosed

            default:
                break
            }
        }

        throw LoginError.streamClosed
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
    }

    func reset() async {
        finishCertificateChallenge(approved: false)
        if let runtime, let provisionalClientID {
            await runtime.removeClient(provisionalClientID)
        }
        if let provisionalAccount, let applicationSupportURL {
            try? provisionalAccount.removeStorage(applicationSupportURL: applicationSupportURL)
        }
        provisionalAccount = nil
        provisionalClientID = nil
        applicationSupportURL = nil
        runtime = nil
    }

    private func requestCertificateDecision(
        challenge: CertificateChallenge,
        setPhase: @escaping @MainActor @Sendable (LoginPhase) -> Void
    ) async -> Bool {
        finishCertificateChallenge(approved: false)
        return await withCheckedContinuation { continuation in
            certificateContinuation = continuation
            Task { @MainActor in
                setPhase(.certApprovalRequested(challenge))
            }
        }
    }
}
