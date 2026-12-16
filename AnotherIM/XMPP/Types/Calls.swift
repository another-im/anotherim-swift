import Foundation

// The app's call vocabulary over Tacky's `calls` module and its `host` media
// backend (TACKY-MIGRATION.md §8; another-tacky/lib/taco/modules/calls.tcl,
// lib/media/media_host.tcl). Tacky owns Jingle, the call state machine, the
// ring timers and the SDP; the app owns the peer connection, CallKit and the
// screen. Nothing here reaches the wire by itself: `CallsModel` reads the
// `calls` events into an `ActiveCall`, and `WebRTCWrapper` answers the
// backend's `media HostCommand`s.

enum CallDirection: Equatable, Sendable {
    case outgoing
    case incoming
}

/// Where a call stands, from the `calls` events (`Outgoing`, `Ringing`,
/// `Incoming`, `Active`, `Ended`, `Failed`) and the app's own answer.
enum CallState: Equatable, Sendable {
    /// Outgoing, proposed, nobody ringing yet.
    case calling
    /// Outgoing, the peer's device is alerting (`Ringing`).
    case ringing
    /// Incoming and unanswered here (`Incoming`).
    case incoming
    /// Answered or proceeded; media being set up.
    case connecting
    /// `Active`: the media path is up.
    case connected
    /// `Ended`, with an outcome.
    case ended
    /// `Failed`, with the backend's reason.
    case failed

    var isTerminal: Bool {
        self == .ended || self == .failed
    }
}

/// How a call ended, as calls.tcl's `Finish` names it (`Ended {outcome}`,
/// the history row's `state`).
enum CallOutcome: String, Equatable, Sendable {
    /// Connected, then hung up by either side.
    case ended
    /// Incoming, and nobody here answered.
    case missed
    /// Incoming: declined here; outgoing: the peer declined.
    case declined
    /// Outgoing, and the peer never answered.
    case unanswered
    /// Media or negotiation failed, or the stream went away.
    case failed
    /// Another device of ours took, or ended, the call.
    case otherDevice = "other_device"
    case unknown

    init(wire: String) {
        self = CallOutcome(rawValue: wire) ?? .unknown
    }
}

/// The media a call is placed with; what `ContactInfoScreen` asks for.
enum CallMedia: Equatable, Sendable {
    case audio
    case video

    var isVideo: Bool {
        self == .video
    }
}

/// One emoji of the short authentication string both ends derive from the
/// two DTLS fingerprints (`calls Security {sas_emoji, sas_names}`).
struct CallSASEmoji: Equatable, Hashable, Sendable, Identifiable {
    let emoji: String
    let name: String

    var id: String {
        emoji + name
    }

    /// The wire's two parallel lists as one.
    static func parse(emoji: JSONValue, names: JSONValue) -> [CallSASEmoji] {
        let emojis = emoji.stringArray
        let labels = names.stringArray
        return emojis.enumerated().map { index, symbol in
            CallSASEmoji(emoji: symbol, name: index < labels.count ? labels[index] : "")
        }
    }
}

/// The one call the app shows, keyed by the backend's sid.
struct ActiveCall: Equatable, Identifiable, Sendable {
    /// The backend's sid.
    let id: String
    /// The UUID CallKit knows the call by.
    let callKitID: UUID
    let account: BareJID
    let peer: BareJID
    /// The roster name, or the bare JID.
    var name: String
    let direction: CallDirection
    /// Video was offered or accepted on this call.
    var video: Bool
    var state: CallState
    /// Set once this side answered (incoming) or the peer proceeded (outgoing).
    var isAnswered = false
    /// CallKit has the call (reported incoming, or a fulfilled start action).
    var isKnownToCallKit = false
    /// The end came through a CallKit action, so CallKit is not told again.
    var endedByCallKit = false
    var connectedAt: Date?
    var finishedAt: Date?
    /// `Ended {outcome}`; `.failed` for `Failed`.
    var outcome: CallOutcome?
    /// `Failed {reason}` / `Ended {reason}` in the backend's words.
    var endReason = ""
    /// The last `Warning {reason}`.
    var warning = ""
    /// `omemo` when the peer's DTLS fingerprint came sealed with an OMEMO key.
    var encryption = ""
    /// The OMEMO key's trust when `encryption == "omemo"`.
    var trust = ""
    var sas: [CallSASEmoji] = []
    var isMuted = false
    var isSpeakerEnabled = false
    /// The camera is meant to be on (the toggle; `calls set_video`).
    var isVideoEnabled = false
    /// A local video track exists and captures.
    var isLocalVideoAvailable = false
    /// The peer's video track is rendering.
    var isRemoteVideoAvailable = false
    /// What the peer says of its side (`PeerState`, XEP-0167 session-info): it muted its camera, its microphone,
    /// or has us on hold
    var peerVideoMuted = false
    var peerAudioMuted = false
    var peerHeld = false
    /// Our camera is not the back one, so the self-view is drawn as a mirror.
    var isSelfViewMirrored = true

    init(
        id: String,
        callKitID: UUID = UUID(),
        account: BareJID,
        peer: BareJID,
        name: String,
        direction: CallDirection,
        video: Bool,
        state: CallState
    ) {
        self.id = id
        self.callKitID = callKitID
        self.account = account
        self.peer = peer
        self.name = name
        self.direction = direction
        self.video = video
        self.state = state
        isSpeakerEnabled = video
        isVideoEnabled = video
    }

    var isVideo: Bool {
        video
    }

    var isIncomingRinging: Bool {
        direction == .incoming && state == .incoming
    }

    /// Not over yet.
    var isLive: Bool {
        !state.isTerminal
    }

    var isEndingOrFinished: Bool {
        state.isTerminal
    }

    var sasEmoji: [String] {
        sas.map(\.emoji)
    }

    /// The peer sends no picture now: its last frame would stay frozen on screen.
    var isPeerVideoPaused: Bool {
        peerVideoMuted || peerHeld
    }

    /// The peer's camera is there and sends: shown on the call's screen and in the system's picture in picture; a
    /// paused one shows their picture, not its last frame frozen.
    var isRemoteVideoReady: Bool {
        isRemoteVideoAvailable && state == .connected && !isPeerVideoPaused
    }

    /// `PeerState` carries the whole state after the change.
    mutating func takePeerState(_ state: TackyTypes.CallsPeerStateEvent) {
        peerVideoMuted = state.videoMuted
        peerAudioMuted = state.audioMuted
        peerHeld = state.held
    }
}

/// One `media HostCommand` for the app's peer connection (media_host.tcl):
/// `op` names the verb, `pc` the connection, and the rest is the verb's own.
struct MediaHostCommand: Equatable, Sendable {
    let op: String
    let pc: String
    let args: JSONValue

    var track: String {
        args["track"].stringValue
    }

    var sdp: String {
        args["sdp"].stringValue
    }

    /// `offer`, `answer`, or `""` (which means: whatever fits the signalling state).
    var sdpType: String {
        args["sdpType"].stringValue
    }

    /// createPeer's: only TURN-relayed candidates (`ice_relay_only`, libtacky 1.2.13).
    var relayOnly: Bool {
        args["relayOnly"].boolValue
    }
}

/// An ICE server the backend fetched (XEP-0215), from the URL extdisco.tcl
/// renders: `turn:user:pass@host:port?transport=udp`. libwebrtc takes the
/// credentials apart from the URL, so they are split off here.
struct ICEServerSpec: Equatable, Sendable {
    let url: String
    let username: String
    let credential: String

    init?(wire: String) {
        let text = wire.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = String(text[..<colon]).lowercased()
        guard ["stun", "stuns", "turn", "turns"].contains(scheme) else { return nil }
        var body = String(text[text.index(after: colon)...])
        var query = ""
        if let question = body.firstIndex(of: "?") {
            query = String(body[question...])
            body = String(body[..<question])
        }
        var username = ""
        var credential = ""
        if let at = body.lastIndex(of: "@") {
            let userinfo = String(body[..<at])
            body = String(body[body.index(after: at)...])
            if let separator = userinfo.firstIndex(of: ":") {
                username = String(userinfo[..<separator]).removingPercentEncoding ?? String(userinfo[..<separator])
                let rawCredential = String(userinfo[userinfo.index(after: separator)...])
                credential = rawCredential.removingPercentEncoding ?? rawCredential
            } else {
                username = userinfo.removingPercentEncoding ?? userinfo
            }
        }
        guard !body.isEmpty else { return nil }
        url = "\(scheme):\(body)\(query)"
        self.username = username
        self.credential = credential
    }

    static func parse(_ value: JSONValue) -> [ICEServerSpec] {
        value.stringArray.compactMap(ICEServerSpec.init(wire:))
    }
}

/// One logged call for the history screen: a `calls history` row (or a
/// `message New` whose `content.type == "call"`) with the chat it lives in.
struct CallHistoryEntry: Equatable, Sendable, Identifiable {
    struct EntryID: Hashable, Sendable {
        let owner: BareJID
        let timestamp: Int64
    }

    let owner: BareJID
    let peer: BareJID
    let message: TackyMessage
    let call: TackyCallLog

    var id: EntryID {
        EntryID(owner: owner, timestamp: message.timestamp)
    }

    var date: Date {
        message.date
    }

    var direction: CallDirection {
        call.outgoing ? .outgoing : .incoming
    }

    var isMissed: Bool {
        call.state == .missed
    }

    /// `nil` when the row does not name its chat or the JID is unreadable.
    init?(owner: BareJID, message: TackyMessage) {
        guard let call = message.call else { return nil }
        let chat = message.jid.isEmpty ? message.raw["chat_jid"].stringValue : message.jid
        guard let peer = try? BareJID(chat: chat) else { return nil }
        self.owner = owner
        self.peer = peer
        self.message = message
        self.call = call
    }
}
