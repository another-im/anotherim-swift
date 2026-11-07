import Foundation

/// The one-to-one call in flight, or just over, as its screen shows it.
public struct OngoingCall: Identifiable, Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        /// Outgoing, nobody ringing yet.
        case calling
        /// Outgoing, the peer's device is alerting.
        case ringing
        /// Incoming and not answered here.
        case incoming
        /// Answered; the media is being set up.
        case connecting
        case connected
        case ended
        case failed
    }

    /// One emoji of the short authentication string both ends derive from
    /// the two DTLS fingerprints; read aloud and compared, they catch a swap.
    public struct Emoji: Hashable, Sendable {
        public var emoji: String
        public var name: String

        public init(emoji: String, name: String) {
            (self.emoji, self.name) = (emoji, name)
        }
    }

    /// The backend's session id.
    public var id: String
    public var peer: ChatID
    public var name: String
    public var outgoing: Bool
    /// Video was offered or accepted.
    public var video: Bool
    public var phase: Phase
    public var connectedAt: Date?
    /// How it ended; nil while it is live.
    public var outcome: CallLog.Outcome?
    /// The backend's words for a failure or an end.
    public var reason: String
    /// The last warning, in the backend's words.
    public var warning: String
    /// The OMEMO key's trust ("trusted", "undecided", …) when the peer's
    /// fingerprint came sealed with one; nil when it did not.
    public var omemoTrust: String?
    public var sas: [Emoji]
    public var muted: Bool
    public var speaker: Bool
    /// The camera is meant to be on.
    public var cameraOn: Bool
    /// Our camera captures.
    public var localVideo: Bool
    /// The peer's video renders.
    public var remoteVideo: Bool

    public init(
        id: String, peer: ChatID, name: String, outgoing: Bool, video: Bool = false, phase: Phase,
        connectedAt: Date? = nil, outcome: CallLog.Outcome? = nil, reason: String = "", warning: String = "",
        omemoTrust: String? = nil, sas: [Emoji] = [], muted: Bool = false, speaker: Bool? = nil,
        cameraOn: Bool? = nil, localVideo: Bool = false, remoteVideo: Bool = false
    ) {
        (self.id, self.peer, self.name, self.outgoing, self.video, self.phase) = (id, peer, name, outgoing, video, phase)
        (self.connectedAt, self.outcome, self.reason, self.warning) = (connectedAt, outcome, reason, warning)
        (self.omemoTrust, self.sas, self.muted) = (omemoTrust, sas, muted)
        (self.speaker, self.cameraOn) = (speaker ?? video, cameraOn ?? video)
        (self.localVideo, self.remoteVideo) = (localVideo, remoteVideo)
    }

    /// Incoming and waiting for an answer here.
    public var isRinging: Bool { !outgoing && phase == .incoming }
    public var isOver: Bool { phase == .ended || phase == .failed }
}

/// A room's call we are in: who else is, and our own controls.
public struct GroupCall: Hashable, Sendable {
    public struct Participant: Identifiable, Hashable, Sendable {
        /// How our leg with them stands.
        public enum Leg: Hashable, Sendable {
            case preparing, waiting, connecting, connected, left
            /// The room hides their address: no leg can be made with them.
            case unreachable
        }

        public var nick: String
        public var jid: String?
        public var leg: Leg
        public var video: Bool

        public init(nick: String, jid: String? = nil, leg: Leg, video: Bool = false) {
            (self.nick, self.jid, self.leg, self.video) = (nick, jid, leg, video)
        }

        public var id: String { nick }

        /// `groupcall participants`' `state` and `preparing`; an unknown word
        /// waits, or cannot be reached without an address.
        public static func leg(state: String, preparing: Bool, jid: String?) -> Leg {
            if preparing { return .preparing }
            switch state {
            case "active": return .connected
            case "connecting", "new", "proceeded": return .connecting
            case "ended": return .left
            default: return (jid ?? "").isEmpty ? .unreachable : .waiting
            }
        }
    }

    /// The chat it was joined from.
    public var chat: ChatID
    /// The call's own room.
    public var room: String
    public var participants: [Participant]
    public var muted: Bool
    public var speaker: Bool
    public var cameraOn: Bool

    public init(chat: ChatID, room: String, participants: [Participant] = [], muted: Bool = false, speaker: Bool = true, cameraOn: Bool = false) {
        (self.chat, self.room, self.participants, self.muted, self.speaker, self.cameraOn) = (chat, room, participants, muted, speaker, cameraOn)
    }
}

/// A refusal to say until it is dismissed: a call not placed (busy, no
/// permission, the server said no) or a ringing call that could not be answered.
public struct CallNotice: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case notPlaced, notAnswered
    }

    public var kind: Kind
    /// The app's or the backend's words.
    public var text: String

    public init(_ kind: Kind, _ text: String) {
        (self.kind, self.text) = (kind, text)
    }
}

/// Everything the call screens show: the call, the group call, and a
/// refusal to say once.
public struct CallsState: Hashable, Sendable {
    public var call: OngoingCall?
    public var group: GroupCall?
    public var notice: CallNotice?

    public init(call: OngoingCall? = nil, group: GroupCall? = nil, notice: CallNotice? = nil) {
        (self.call, self.group, self.notice) = (call, group, notice)
    }

    /// A call or group call is under way (an ended call still on the screen is not).
    public var isLive: Bool {
        group != nil || call.map { !$0.isOver } ?? false
    }
}

/// What the call screens ask. Mute, speaker and camera act on the
/// one-to-one call when there is one, else on the group call.
public enum CallAction: Hashable, Sendable {
    case accept, decline, hangUp
    /// Place the ended outgoing call again.
    case callAgain
    /// Take the ended call off the screen.
    case close
    case mute, speaker, camera, switchCamera
    case dismissNotice
    case leaveGroup
}

/// Whose video a view draws; the app makes the view (WebRTC stays there).
public enum CallVideo: Hashable, Sendable {
    case local, remote
}

/// The calls: the log of every enabled account, newest first, and the call
/// in flight with its controls.
public struct CallsClient: Sendable {
    /// A page of the log older than `before` (from the newest when nil); empty at the end.
    public var history: @MainActor @Sendable (_ before: CallItem?) async throws -> [CallItem]
    /// The log changed: a call was logged, a name changed, an account came back.
    public var historyChanges: @MainActor @Sendable () -> AsyncStream<Void>
    /// Off the log, for good.
    public var delete: @MainActor @Sendable (_ item: CallItem) async throws -> Void
    /// Place a call; a refusal comes back as the state's `notice`.
    public var start: @MainActor @Sendable (_ peer: ChatID, _ video: Bool) -> Void
    public var state: @MainActor @Sendable () -> CallsState
    public var stateChanges: @MainActor @Sendable () -> AsyncStream<CallsState>
    public var perform: @MainActor @Sendable (_ action: CallAction) async throws -> Void
    /// Every enabled account's contacts who can be called (not ourselves, not
    /// the blocked), for New Call.
    public var contacts: @MainActor @Sendable () async -> [ContactHit]

    public init(
        history: @escaping @MainActor @Sendable (CallItem?) async throws -> [CallItem],
        historyChanges: @escaping @MainActor @Sendable () -> AsyncStream<Void>,
        delete: @escaping @MainActor @Sendable (CallItem) async throws -> Void,
        start: @escaping @MainActor @Sendable (ChatID, Bool) -> Void,
        state: @escaping @MainActor @Sendable () -> CallsState,
        stateChanges: @escaping @MainActor @Sendable () -> AsyncStream<CallsState>,
        perform: @escaping @MainActor @Sendable (CallAction) async throws -> Void,
        contacts: @escaping @MainActor @Sendable () async -> [ContactHit] = { [] }
    ) {
        (self.history, self.historyChanges, self.delete, self.start) = (history, historyChanges, delete, start)
        (self.state, self.stateChanges, self.perform, self.contacts) = (state, stateChanges, perform, contacts)
    }
}
