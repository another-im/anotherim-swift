import Foundation

enum AuthFlowFailure: Error, Equatable {
    case invalidAccountJid
    case invalidCredentials
    case certificateRejected
    case certificateApprovalFailed
    case connectionFailed
    case streamClosed
    case unknown

    var localizedText: String {
        switch self {
        case .invalidAccountJid:
            L10n.Auth.Error.invalidAccountJid

        case .invalidCredentials:
            L10n.Auth.Error.invalidCredentials

        case .certificateRejected:
            L10n.Auth.Error.certificateRejected

        case .certificateApprovalFailed:
            L10n.Auth.Error.certificateApprovalFailed

        case .connectionFailed:
            L10n.Auth.Error.connectionFailed

        case .streamClosed:
            L10n.Auth.Error.streamClosed

        case .unknown:
            L10n.Auth.Error.unknown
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
