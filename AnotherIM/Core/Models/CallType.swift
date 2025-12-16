import SwiftUI

enum CallType {
    case audio
    case video
}

// MARK: - UI

extension CallType {
    var icon: Image {
        switch self {
        case .audio:
            Image(systemName: "phone.fill")

        case .video:
            Image(systemName: "video.fill")
        }
    }

    var outgoingTitle: String {
        switch self {
        case .audio:
            L10n.Call.Status.Audio.outgoing

        case .video:
            L10n.Call.Status.Video.outgoing
        }
    }

    var incomingTitle: String {
        switch self {
        case .audio:
            L10n.Call.Status.Audio.incoming

        case .video:
            L10n.Call.Status.Video.incoming
        }
    }

    var finishedTitle: String {
        switch self {
        case .audio:
            L10n.Call.Status.Audio.finished
            
        case .video:
            L10n.Call.Status.Video.finished
        }
    }

    func activeTitle(duration: String) -> String {
        switch self {
        case .audio:
            L10n.Call.Status.Audio.active(duration)

        case .video:
            L10n.Call.Status.Video.active(duration)
        }
    }
}
