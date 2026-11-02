#if os(iOS)
import CallKit
#endif
import Foundation

extension CallsModel {
    /// The bare JID of a `from`/`to` field, which the backend sends bare
    /// already; a resource is dropped if one ever appears.
    func bareJID(_ fullJID: String) -> BareJID? {
        let raw = fullJID.split(separator: "/", maxSplits: 1).first.map(String.init) ?? fullJID
        return try? BareJID(raw)
    }

    /// What CallKit is told when the backend reports the end of a call.
    nonisolated static func callKitReason(_ outcome: CallOutcome, direction: CallDirection) -> CXCallEndedReason {
        switch outcome {
        case .ended:
            .remoteEnded

        case .declined:
            direction == .incoming ? .declinedElsewhere : .remoteEnded

        case .missed, .unanswered:
            .unanswered

        case .otherDevice:
            direction == .incoming ? .answeredElsewhere : .remoteEnded

        case .failed, .unknown:
            .failed
        }
    }

    /// A `calls list` row's lifecycle word as the app's state (the JS
    /// client's `seededState`).
    nonisolated static func seededState(_ row: CallRow) -> CallState {
        let incoming = row.direction == "incoming" || row.direction == "in"
        switch row.state {
        case "proposed":
            return row.peerRinging ? .ringing : .calling

        case "ringing":
            return incoming ? .incoming : .ringing

        case "active":
            return .connected

        default:
            // proceeded, new, connecting: media is being set up somewhere.
            return .connecting
        }
    }
}
