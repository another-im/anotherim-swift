import Foundation

/// What the app reports when the backend refuses something, cannot be
/// reached, or an input is wrong before it is sent.
///
/// The backend's own text (`["error", token, message]`, `conn AuthError
/// {message}`) is kept as it came and shown as it came: the Qt and JS
/// clients do the same, and the words are the backend's to choose.
struct XMPPError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    enum Kind: Equatable, Sendable {
        /// A request was refused; `message` is the backend's text.
        case backend
        /// The backend is not running, or died.
        case notRunning
        /// The session is not connected, so an online action cannot go out.
        case offline
        /// `conn AuthError`: the password or token refused.
        case authenticationFailed
        /// `conn AuthError` for anything else (`AuthFailure.code`, a session replaced, a dead link):
        /// `message` is the app's words for it.
        case signInRefused
        /// `conn ConnError` / `conn Disconnected`.
        case connectionFailed
        /// No reply, or a connect that never finished.
        case timeout
        /// An account, chat or row the app asked about is not there.
        case notFound
        /// Bad input, before anything was sent.
        case invalidArgument
        /// The account is already configured.
        case alreadyExists
        case cancelled
        case unsupported
        case internalError
    }

    let kind: Kind
    let message: String

    init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    var description: String {
        message
    }

    var errorDescription: String? {
        message
    }

    /// Whether trying again later could succeed on its own.
    var retryable: Bool {
        switch kind {
        case .offline, .connectionFailed, .timeout: return true
        default: return false
        }
    }

    static func invalidJID(_ value: String) -> XMPPError {
        XMPPError(.invalidArgument, "Invalid Jabber ID: \(value)")
    }

    static func invalidArgument(_ message: String) -> XMPPError {
        XMPPError(.invalidArgument, message)
    }

    static let notRunning = XMPPError(.notRunning, "The backend is not running.")
    static let offline = XMPPError(.offline, "Not connected.")
    static let cancelled = XMPPError(.cancelled, "Cancelled.")
    static let internalError = XMPPError(.internalError, "Internal error.")

    static func notFound(_ what: String) -> XMPPError {
        XMPPError(.notFound, "\(what) not found.")
    }

    static func alreadyExists(_ jid: String) -> XMPPError {
        XMPPError(.alreadyExists, "\(jid) is already configured.")
    }

    static func timeout(_ what: String) -> XMPPError {
        XMPPError(.timeout, "\(what) timed out.")
    }

    static func unsupported(_ what: String) -> XMPPError {
        XMPPError(.unsupported, "\(what) is not supported.")
    }

    /// The backend's refusal, or the transport's fault, as one of these.
    static func from(_ error: any Error) -> XMPPError {
        if let error = error as? XMPPError { return error }
        if let error = error as? TackyError {
            switch error {
            case .backend(let message): return XMPPError(.backend, message)
            case .dead(let reason): return XMPPError(.notRunning, "The backend stopped: \(reason)")
            case .notRunning: return .notRunning
            case .timeout(let module, let method): return XMPPError(.timeout, "No reply to \(module) \(method).")
            case .badReply(let what): return XMPPError(.internalError, "Unexpected reply: \(what).")
            }
        }
        if error is CancellationError { return .cancelled }
        return XMPPError(.internalError, error.localizedDescription)
    }
}

/// The words an error is shown with, one rule everywhere (anotherim-js state/observable.ts `errorText`):
/// the backend's own text, the app's words for a backend that stopped or did not answer, any other
/// error's own description.
enum ErrorText {
    nonisolated static func message(_ error: any Error) -> String {
        XMPPError.from(error).message
    }
}
