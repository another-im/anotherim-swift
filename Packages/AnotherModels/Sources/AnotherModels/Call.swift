import AnotherFormat
import Foundation

/// A call that happened, as its history row and its transcript row show it.
public struct CallLog: Hashable, Sendable {
    public enum Outcome: String, Hashable, Sendable {
        case ended, missed, declined, unanswered, failed
        case otherDevice = "other_device"
    }

    public var outcome: Outcome
    /// From the call's own `direction`: a call row's `is_outgoing` is always false.
    public var outgoing: Bool
    public var video: Bool
    public var duration: Double

    public init(outcome: Outcome, outgoing: Bool, video: Bool = false, duration: Double = 0) {
        (self.outcome, self.outgoing, self.video, self.duration) = (outcome, outgoing, video, duration)
    }

    /// The wire's `state` and `direction`.
    public init(state: String, direction: String, video: Bool, durationMilliseconds: Int64) {
        self.init(
            outcome: Outcome(rawValue: state) ?? .ended, outgoing: direction == "out",
            video: video, duration: Double(durationMilliseconds) / 1000
        )
    }

    /// Red in the log and the transcript: only what the user missed, or what
    /// broke (as the system's Phone does): an incoming call nobody answered
    /// is missed too; a declined one, or ours unanswered, is the ordinary grey.
    public var isAlarming: Bool {
        outcome == .missed || outcome == .failed || (outcome == .unanswered && !outgoing)
    }

    public var title: String {
        switch outcome {
        case .ended: localized(outgoing ? (video ? "Outgoing video call" : "Outgoing call") : (video ? "Incoming video call" : "Incoming call"))
        case .missed: localized(video ? "Missed video call" : "Missed call")
        case .declined: localized(video ? "Declined video call" : "Declined call")
        case .unanswered: outgoing ? localized("No answer") : localized(video ? "Missed video call" : "Missed call")
        case .failed: localized(video ? "Failed video call" : "Failed call")
        case .otherDevice: localized("Answered elsewhere")
        }
    }

    public var symbol: String {
        if isAlarming { return video ? "video.slash" : "phone.down" }
        if video { return "video" }
        return outgoing ? "phone.arrow.up.right" : "phone.arrow.down.left"
    }

    /// The length, only for a call that was talked.
    public var durationText: String? {
        outcome == .ended && duration > 0 ? AnotherFormat.duration(duration) : nil
    }
}

/// A row of the call history.
public struct CallItem: Identifiable, Hashable, Sendable {
    public var id: String
    public var peer: ChatID
    public var name: String
    public var date: Date
    public var log: CallLog
    /// The history row's timestamp (microseconds): where the next page starts, what deleting it names.
    public var key: Int64

    public init(id: String, peer: ChatID, name: String, date: Date, log: CallLog, key: Int64? = nil) {
        (self.id, self.peer, self.name, self.date, self.log) = (id, peer, name, date, log)
        self.key = key ?? Int64(date.timeIntervalSince1970 * 1_000_000)
    }
}
