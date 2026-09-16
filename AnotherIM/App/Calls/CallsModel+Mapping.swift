import CallKit
import Foundation

extension CallsModel {
    func bareJID(_ fullJID: String) -> BareJID? {
        let raw = fullJID.split(separator: "/", maxSplits: 1).first.map(String.init) ?? fullJID
        return try? BareJID(raw)
    }

    func finishReason(_ reason: XMPPCallReason) -> Call.FinishReason {
        switch reason {
        case .success, .none:
            .ended

        case .busy:
            .busy

        case .decline:
            .declined

        case .cancel:
            .cancelled

        case .connectivityError:
            .connectivityError

        case .failedApplication, .generalError, .unknown:
            .applicationError

        case .timeout:
            .timeout

        case .unsupportedApplications:
            .unsupported
        }
    }

    nonisolated static func callKitReason(_ reason: Call.FinishReason) -> CXCallEndedReason {
        switch reason {
        case .ended, .declined, .cancelled:
            .remoteEnded

        case .busy, .timeout:
            .unanswered

        case .answeredElsewhere:
            .answeredElsewhere

        // swiftlint:disable indentation_width
        case .unsupported,
             .connectivityError,
             .applicationError,
             .identityUntrusted,
             .permissionDenied,
             .callKitFailed,
             .accountUnavailable:
            .failed
        }
        // swiftlint:enable indentation_width
    }
}
