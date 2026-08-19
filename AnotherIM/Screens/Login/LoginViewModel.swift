import AnotherXMPPC
import Foundation
import SwiftUI

// MARK: - Enums
enum LoginPhase: Equatable {
    case idle
    case inProgress
    case certApprovalRequested(CertificateChallenge)
    case completed(BareJID)
    case error(String)
}

enum LoginError: Error, Equatable {
    case invalidCredentials
    case certificateRejected
    case serverUnavailable
    case connectionFailed
    case certificateApprovalFailed
    case streamClosed
    case accountAlreadyExists
    case unknown

    var localizedText: String {
        switch self {
        case .invalidCredentials:
            L10n.Login.Error.invalidCredentials

        case .certificateRejected:
            L10n.Certificate.Error.certificateRejected

        case .serverUnavailable:
            L10n.Login.Error.serverUnavailable

        case .connectionFailed:
            L10n.Login.Error.connectionFailed

        case .certificateApprovalFailed:
            L10n.Certificate.Error.certificateApprovalFailed

        case .streamClosed:
            L10n.Login.Error.streamClosed

        case .accountAlreadyExists:
            L10n.Settings.Accounts.Error.alreadyExists

        case .unknown:
            L10n.Login.Error.unknown
        }
    }

    init(error: XMPPError) {
        if error.code == Int32(AXC_STATUS_AUTHENTICATION_FAILED.rawValue) {
            self = .invalidCredentials
        } else if error.code == Int32(AXC_STATUS_CERTIFICATE_UNTRUSTED.rawValue) {
            self = .certificateRejected
        } else if error.code == Int32(AXC_STATUS_TIMEOUT.rawValue) {
            self = .serverUnavailable
        } else if [
            AXC_STATUS_IO,
            AXC_STATUS_TLS,
            AXC_STATUS_CLOSED
        ].contains(where: { error.code == Int32($0.rawValue) }) {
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
    private let worker = LoginWorker()
    private var loginTask: Task<Void, Never>?
    private var attemptNumber = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        loginTask?.cancel()
    }

    var isInputValid: Bool {
        Self.makeBareJID(from: jidText) != nil && !password.isEmpty
    }

    var isLoading: Bool {
        switch loginPhase {
        case .inProgress, .certApprovalRequested:
            true

        case .idle, .completed, .error:
            false
        }
    }

    func startLogin() {
        guard loginTask == nil else { return }
        attemptNumber += 1
        let currentAttempt = attemptNumber
        loginTask = Task { [weak self] in
            guard let self else { return }
            await performLogin(attempt: currentAttempt)
        }
    }

    func approveCert() async {
        await worker.finishCertificateChallenge(approved: true)
    }

    func rejectCert() async {
        await worker.finishCertificateChallenge(approved: false)
    }

    func reset() async {
        attemptNumber += 1
        loginTask?.cancel()
        loginTask = nil
        await worker.reset()
        loginPhase = .idle
    }

    static func makeBareJID(from text: String) -> BareJID? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let jid = try? BareJID(value), jid.localpart != nil else { return nil }
        return jid
    }

    private func performLogin(attempt currentAttempt: Int) async {
        defer {
            if attemptNumber == currentAttempt {
                loginTask = nil
            }
        }

        guard let bareJID = Self.makeBareJID(from: jidText), !password.isEmpty else {
            loginPhase = .error(LoginError.invalidCredentials.localizedText)
            return
        }

        loginPhase = .inProgress
        do {
            try await appEnv.ensureAccountCanBeAdded(bareJID)
            let runtime = try appEnv.xmppRuntime()
            let applicationSupportURL = try appEnv.vault.applicationSupportURL
            let result = try await worker.authenticate(
                bareJID: bareJID,
                password: password,
                runtime: runtime,
                applicationSupportURL: applicationSupportURL
            ) { [weak self] phase in
                guard self?.attemptNumber == currentAttempt else { return }
                self?.loginPhase = phase
            }

            guard attemptNumber == currentAttempt else { return }
            try await appEnv.saveAndStartAccount(
                result.account,
                provisionalClientID: result.clientID,
                trustedCertificates: result.trustedCertificates,
                onPromoted: {
                    await self.worker.forgetProvisionalClient()
                }
            )
            guard attemptNumber == currentAttempt else { return }
            loginPhase = .completed(result.account.bareJID)
        } catch is CancellationError {
            if attemptNumber == currentAttempt {
                await worker.reset()
            }
        } catch is AccountManagementError {
            await handleFailure(.accountAlreadyExists, attempt: currentAttempt)
        } catch let error as LoginError {
            await handleFailure(error, attempt: currentAttempt)
        } catch let error as XMPPError {
            await handleFailure(LoginError(error: error), attempt: currentAttempt)
        } catch {
            await handleFailure(.unknown, attempt: currentAttempt)
        }
    }

    private func handleFailure(_ error: LoginError, attempt: Int) async {
        guard attemptNumber == attempt else { return }
        await worker.reset()
        guard attemptNumber == attempt else { return }
        loginPhase = .error(error.localizedText)
    }
}

private actor LoginWorker {
    struct Result {
        let account: AccountRecord
        let clientID: XMPPClientID
        let trustedCertificates: [CertificateChallenge]
    }

    private var runtime: XMPPRuntime?
    private var provisionalAccount: AccountRecord?
    private var provisionalClientID: XMPPClientID?
    private var applicationSupportURL: URL?
    private var trustedCertificates: [CertificateChallenge] = []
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
                return Result(
                    account: account,
                    clientID: clientID,
                    trustedCertificates: trustedCertificates
                )

            case .certificateChallenge(let challenge):
                let approved = await requestCertificateDecision(
                    challenge: challenge,
                    setPhase: setPhase
                )
                if approved {
                    rememberTrustedCertificate(challenge)
                    await setPhase(.inProgress)
                    _ = try await runtime.approveCertificate(challenge, for: clientID)
                } else {
                    _ = try? await runtime.rejectCertificate(challenge, for: clientID)
                    throw LoginError.certificateRejected
                }

            case .saslFailed(let error), .error(let error):
                throw error

            case .actionResult(let result):
                if let error = result.error {
                    throw error
                }
                if result.status == .failed || result.status == .cancelled {
                    throw LoginError.streamClosed
                }

            case .disconnected(let error):
                if let error {
                    throw error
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
        trustedCertificates.removeAll()
        runtime = nil
        finishCertificateChallenge(approved: false)
    }

    func reset() async {
        finishCertificateChallenge(approved: false)
        if let runtime, let provisionalClientID {
            try? await runtime.removeClient(provisionalClientID)
        }
        if let provisionalAccount, let applicationSupportURL {
            try? provisionalAccount.removeStorage(applicationSupportURL: applicationSupportURL)
        }
        provisionalAccount = nil
        provisionalClientID = nil
        applicationSupportURL = nil
        trustedCertificates.removeAll()
        runtime = nil
    }

    private func rememberTrustedCertificate(_ challenge: CertificateChallenge) {
        let alreadyStored = trustedCertificates.contains { trusted in
            trusted.matchesEndpointAndFingerprint(challenge)
        }
        if !alreadyStored {
            trustedCertificates.append(challenge)
        }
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
