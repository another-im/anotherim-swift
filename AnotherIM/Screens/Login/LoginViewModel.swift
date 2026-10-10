import Foundation
import SwiftUI

// MARK: - Enums
enum LoginPhase: Equatable {
    case idle
    case inProgress
    case completed(BareJID)
    case error(String)
}

// MARK: - Model
/// JID + password sign-in over the backend: `account add` + `enable` and a
/// wait for the first verdict (`AppEnvironment.login`). The words of a
/// failure are the backend's, except a bad password, which keeps the app's
/// own wording. There is no certificate step any more (TACKY-MIGRATION.md
/// §5, D3): the backend's TLS policy decides.
@MainActor
final class LoginViewModel: ObservableObject {
    @Published var jidText = ""
    @Published var password = ""
    /// An optional XEP-0156-less way in: the WebSocket endpoint, under "Advanced".
    @Published var websocketURL = ""
    @Published var showsAdvanced = false
    @Published private(set) var loginPhase: LoginPhase = .idle

    private let appEnv: AppEnvironment
    private var loginTask: Task<Void, Never>?
    private var attemptNumber = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        loginTask?.cancel()
    }

    var isInputValid: Bool {
        Self.makeBareJID(from: jidText) != nil && !password.isEmpty && websocketURLError == nil
    }

    var isLoading: Bool {
        if case .inProgress = loginPhase { return true }
        return false
    }

    var websocketURLError: String? {
        Self.websocketURLError(for: websocketURL)
    }

    /// A WebSocket URL, when given, must be `ws://` or `wss://` with a host;
    /// empty is fine (the backend resolves the server). Shared by the
    /// sign-up and the account page.
    static func websocketURLError(for text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard
            let url = URL(string: value),
            let scheme = url.scheme?.lowercased(),
            scheme == "ws" || scheme == "wss",
            url.host != nil
        else {
            return String(localized: "Login.Error.invalidWebsocketUrl", defaultValue: "Enter a ws:// or wss:// address")
        }
        return nil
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

    func reset() {
        attemptNumber += 1
        loginTask?.cancel()
        loginTask = nil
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
            loginPhase = .error(String(localized: .loginErrorInvalidCredentials))
            return
        }

        let endpoint = websocketURL.trimmingCharacters(in: .whitespacesAndNewlines)
        loginPhase = .inProgress
        do {
            try await appEnv.login(bareJID, password: password, websocketURL: endpoint.isEmpty ? nil : endpoint)
            guard attemptNumber == currentAttempt else { return }
            loginPhase = .completed(bareJID)
        } catch is CancellationError {
            // `reset()` ran; the phase is already idle.
        } catch {
            guard attemptNumber == currentAttempt else { return }
            loginPhase = .error(Self.message(for: error))
        }
    }

    /// The backend's text, except for a bad password, where the app's own
    /// wording is kept.
    static func message(for error: any Error) -> String {
        if let error = error as? AccountManagementError {
            return error.localizedDescription
        }
        let xmppError = XMPPError.from(error)
        switch xmppError.kind {
        case .authenticationFailed:
            return String(localized: .loginErrorInvalidCredentials)

        case .alreadyExists:
            return String(localized: .settingsAccountsErrorAlreadyExists)

        case .timeout:
            return String(localized: .loginErrorServerUnavailable)

        default:
            return xmppError.message.isEmpty ? String(localized: .loginErrorUnknown) : xmppError.message
        }
    }
}
