import Foundation

// The app's call vocabulary over Tacky's `calls` module and its `host` media
// backend (TACKY-MIGRATION.md §8; another-tacky/lib/taco/modules/calls.tcl,
// lib/media/media_host.tcl). Tacky owns Jingle, the call state machine, the
// ring timers and the SDP; the app owns the peer connection, CallKit and the
// screen. Nothing here reaches the wire by itself: `CallsModel` reads the
// `calls` events into a `CallSnapshot`, and `WebRTCWrapper` answers the
// backend's `media HostCommand`s.

enum CallDirection: Equatable, Sendable {
    case outgoing
    case incoming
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
