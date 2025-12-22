import SwiftUI

// MARK: - Type of Call

enum CallType {
    case audio
    case video
}

// MARK: - Status of Call

enum CallStatus {
    case ringing
    case connecting
    case reconnecting
    case active(duration: String)
    case busy
    case hold
    case failed
    case finished
}

// UI
extension CallStatus {
    var label: String {
        switch self {
        case .ringing:
            L10n.Call.Status.ringing

        case .connecting:
            L10n.Call.Status.connecting

        case .reconnecting:
            L10n.Call.Status.reconnecting

        case let .active(duration):
            duration

        case .busy:
            L10n.Call.Status.busy

        case .hold:
            L10n.Call.Status.hold

        case .failed:
            L10n.Call.Status.failed

        case .finished:
            L10n.Call.Status.finished
        }
    }
}
