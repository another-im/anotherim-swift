import Foundation

enum RegistrationFlowFailure: Error, Equatable {
    case invalidServer
    case invalidUsername
    case passwordMismatch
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
        case .invalidServer:
            L10n.Registration.Error.invalidServer

        case .invalidUsername:
            L10n.Registration.Error.invalidUsername

        case .passwordMismatch:
            L10n.Registration.Error.passwordMismatch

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
        let normalizedReason = reason.lowercased()

        if
            normalizedReason.contains("conflict")
            || normalizedReason.contains("already")
            || normalizedReason.contains("exists")
        {
            self = .usernameTaken
        } else if
            normalizedReason.contains("not-acceptable")
            || normalizedReason.contains("bad-request")
            || normalizedReason.contains("captcha")
            || normalizedReason.contains("missingrequiredfield")
        {
            self = .challengeRejected
        } else if
            normalizedReason.contains("policy-violation")
            || normalizedReason.contains("resource-constraint")
            || normalizedReason.contains("too many")
            || normalizedReason.contains("too-many")
        {
            self = .tooManyRequests
        } else if
            normalizedReason.contains("service-unavailable")
            || normalizedReason.contains("registrationparseerror")
            || normalizedReason.contains("noregistrationfields")
        {
            self = .registrationUnavailable
        } else if normalizedReason.contains("certificate rejected") {
            self = .certificateRejected
        } else if
            normalizedReason.contains("connectionunavailable")
            || normalizedReason.contains("connection unavailable")
        {
            self = .connectionFailed
        } else {
            self = .unknown
        }
    }
}
