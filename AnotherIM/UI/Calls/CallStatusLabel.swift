import SwiftUI

/// The call's state in words, or its time once connected: only then it ticks, once a second, and only this label is
/// drawn again.
struct CallStatusLabel: View {
    let call: ActiveCall

    var body: some View {
        if call.state == .connected {
            TimelineView(.periodic(from: call.lastWholeSecond(at: .now), by: 1)) { context in
                Text(call.status(at: context.date))
            }
        } else {
            Text(call.status(at: .now))
        }
    }
}

extension ActiveCall {
    func status(at date: Date) -> String {
        switch state {
        case .calling: String(localized: .callStatusCalling)
        case .ringing: String(localized: .callStatusRinging)
        case .incoming: String(localized: .callStatusIncoming)
        case .connecting: String(localized: .callStatusConnecting)
        case .connected: duration(to: date)
        case .ended, .failed: finishText
        }
    }

    /// where the time ticks from: the call's whole seconds, not the moment the label came
    func lastWholeSecond(at date: Date) -> Date {
        guard let connectedAt else { return date }
        return connectedAt.addingTimeInterval(max(0, date.timeIntervalSince(connectedAt)).rounded(.down))
    }

    private func duration(to end: Date) -> String {
        guard let connectedAt else { return String(localized: .callStatusActive) }
        let seconds = max(0, Int(end.timeIntervalSince(connectedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// the end in the app's words, from the backend's outcome
    var finishText: String {
        if state == .failed {
            return endReason.localizedCaseInsensitiveContains("media path")
                ? String(localized: .callFinishConnectivity)
                : String(localized: .callFinishApplication)
        }
        switch outcome ?? .ended {
        case .ended, .unknown: return String(localized: .callFinishEnded)
        case .declined: return String(localized: .callFinishDeclined)
        case .unanswered: return String(localized: .callFinishTimeout)
        case .missed: return String(localized: .callFinishCancelled)
        case .otherDevice: return String(localized: .callFinishAnsweredElsewhere)
        case .failed: return String(localized: .callFinishApplication)
        }
    }

    /// what the peer says of its side, in a few words; nil when it sends as usual
    var peerNote: String? {
        if peerHeld {
            return peerPauseNote
        }
        var parts = [peerPauseNote].compactMap(\.self)
        if peerAudioMuted {
            parts.append(String(localized: "Call.peer.muted", defaultValue: "Microphone off"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// the one caption picture in picture has room for: on hold, else their video paused
    var peerPauseNote: String? {
        if peerHeld {
            return String(localized: "Call.peer.held", defaultValue: "On hold")
        }
        if isVideo, peerVideoMuted {
            return String(localized: "Call.peer.videoPaused", defaultValue: "Video paused")
        }
        return nil
    }
}
