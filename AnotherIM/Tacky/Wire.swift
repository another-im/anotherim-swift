import Foundation

// The rows the backend sends, read off `JSONValue`s. The field names are the
// wire's, transcribed from tackyd-json's typed table (`-types`, `-schemas`)
// and another-im-web's `protocol/model.ts`; a field not in that table arrives
// as a string, which the accessors of `JSONValue` take in their stride.
//
// Timestamps are **microseconds** everywhere (`clock microseconds` stamps a
// row); `forward_date` is seconds. `Stamp.qml` says the same on the Qt side.

/// The microsecond stamp of a row, as `Date`.
func dateFromMicroseconds(_ value: Int64) -> Date {
    Date(timeIntervalSince1970: TimeInterval(value) / 1_000_000)
}

func microseconds(from date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
}

/// An RFC 3339 stamp or a number of seconds/microseconds, as `Date`; `nil` when unreadable.
func dateFromWireStamp(_ value: JSONValue) -> Date? {
    if let number = value.double, !(value.string?.contains("T") ?? false) {
        // 0 is the backend's "unset" (a row with no draft, no activity).
        guard number > 0 else { return nil }
        // Microseconds when it is too big to be seconds.
        return number > 1e14 ? Date(timeIntervalSince1970: number / 1_000_000) : Date(timeIntervalSince1970: number)
    }
    guard let text = value.string, !text.isEmpty else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: text)
}

// MARK: - Accounts and connection

/// `conn State` as connection.tcl reports it.
enum TackyConnState: String, Equatable, Sendable {
    case disconnected
    case connecting
    case authenticating
    case binding
    case connected
    case waiting
    case suspended
    /// The host said there is no network (`conn setOnline 0`, LIVENESS.md §9):
    /// held like `suspended`, but the session dials by itself when told the
    /// network is back.
    case offline

    init(wire: String) {
        self = TackyConnState(rawValue: wire) ?? .disconnected
    }
}

/// `account get {acc}`.
struct AccountInfo: Equatable, Sendable {
    let jid: String
    let enabled: Bool
    let password: String
    let host: String
    let port: Int
    let tls: String
    let websocketURL: String
    let resource: String
    let raw: JSONValue

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        enabled = value["enabled"].boolValue
        password = value["password"].stringValue
        host = value["host"].stringValue
        port = value["port"].intValue
        tls = value["tls"].stringValue
        websocketURL = value["websocket_url"].stringValue
        resource = value["resource"].stringValue
        raw = value
    }
}

/// `account linkDevice {acc}`: the sign-in code another device scans.
struct DeviceLink: Equatable, Sendable {
    let jid: String
    let token: String
    let userAgent: String
    let mechanism: String
    let websocketURL: String
    /// The `xmpp:…?login` URI the QR code carries; the only part shown.
    let uri: String

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        token = value["token"].stringValue
        userAgent = value["ua"].stringValue
        mechanism = value["mech"].stringValue
        websocketURL = value["ws"].stringValue
        uri = value["uri"].stringValue
    }
}

// MARK: - Storage

/// `storage status {}`, a bare string.
enum StorageStatus: Equatable, Sendable {
    case plaintext
    case locked
    case unlocked
    case pendingEncrypt
    case pendingDecrypt
    case other(String)

    init(wire: String) {
        switch wire {
        case "plaintext": self = .plaintext
        case "locked": self = .locked
        case "unlocked": self = .unlocked
        case "pending-encrypt": self = .pendingEncrypt
        case "pending-decrypt": self = .pendingDecrypt
        default: self = .other(wire)
        }
    }

    /// Whether the store is open for use (accounts can be read).
    var isOpen: Bool {
        switch self {
        case .plaintext, .unlocked: return true
        default: return false
        }
    }
}

/// `storage info {}`: what the lock screen may offer.
struct StorageLockInfo: Equatable, Sendable {
    /// `passphrase`, `pin`, `device`.
    let slots: [String]
    /// The slots that also need the device's 32 bytes.
    let hardware: [String]
    let autolockSeconds: Int
    /// Why the store is locked (`lockedBy`): `startup`, `manual`, `autolock`, or empty.
    let reason: String

    init(_ value: JSONValue) {
        slots = value["slots"].stringArray
        hardware = value["hardware"].stringArray
        autolockSeconds = value["autolock"].intValue
        reason = value["lockedBy"].stringValue
    }

    var hasPin: Bool { slots.contains("pin") }
    var hasDeviceSlot: Bool { slots.contains("device") }
    var hasPassphrase: Bool { slots.contains("passphrase") }
}

// MARK: - The chat list

/// `chat_entry`: one row of `chatlist get` and of every `chatlist Item`.
struct ChatEntry: Equatable, Sendable, Identifiable {
    let jid: String
    let name: String
    let groupchat: Bool
    /// `chat`, `muc`, `muc3`, `secret`; a backend from before channels sends none.
    let kind: String
    let autojoin: Bool
    let lastActivity: Int64
    let unread: Int
    let unreadMentions: Int
    /// `roster`, `bookmarks`, `free`.
    let source: String
    let subscription: String
    let ask: String
    let roomState: String
    let roomReason: String
    let lastMessage: TackyMessage?
    /// NOTIFY.md §2: with the expiry applied by the backend; re-checked by
    /// `isMuted(at:)` so a bell never outlives its span.
    let muted: Bool
    /// `""`, `never`, or an RFC 3339 stamp.
    let mutedUntil: String
    /// NOTIFY.md §3: the draft other devices published, and its stamp.
    let draft: String
    let draftStamp: String
    let selfChat: Bool
    let pinned: Int
    let callable: Bool
    let blocked: Bool
    let raw: JSONValue

    var id: String { jid }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        name = value["name"].stringValue
        groupchat = value["groupchat"].boolValue
        let wireKind = value["kind"].stringValue
        kind = wireKind.isEmpty ? (value["groupchat"].boolValue ? "muc" : "chat") : wireKind
        autojoin = value["autojoin"].boolValue
        lastActivity = value["last_activity"].int64Value
        unread = value["unread"].intValue
        unreadMentions = value["unread_mentions"].intValue
        source = value["source"].stringValue
        subscription = value["subscription"].stringValue
        ask = value["ask"].stringValue
        roomState = value["room_state"].stringValue
        roomReason = value["room_reason"].stringValue
        lastMessage = value["last_message"].object == nil ? nil : TackyMessage(value["last_message"])
        muted = value["muted"].boolValue
        mutedUntil = value["muted_until"].stringValue
        draft = value["draft"].stringValue
        draftStamp = value["draft_ts"].stringValue
        selfChat = value["self"].boolValue
        pinned = value["pinned"].intValue
        callable = value["callable"].boolValue
        blocked = value["blocked"].boolValue
        raw = value
    }

    /// The bare JID without a room's `?join` suffix.
    var bareJID: String {
        ChatEntry.stripJoin(jid)
    }

    static func stripJoin(_ jid: String) -> String {
        jid.hasSuffix("?join") ? String(jid.dropLast(5)) : jid
    }

    /// The row's mute with its expiry applied on the client too: an instant
    /// already gone is not muted, whatever the flag (NOTIFY.md §7, Qt).
    func isMuted(at now: Date = Date()) -> Bool {
        guard muted else { return false }
        return !ChatEntry.muteExpired(mutedUntil, at: now)
    }

    static func muteExpired(_ until: String, at now: Date) -> Bool {
        guard !until.isEmpty, until != "never" else { return false }
        guard let date = dateFromWireStamp(.string(until)) else { return false }
        return date <= now
    }

    var draftDate: Date? {
        dateFromWireStamp(.string(draftStamp))
    }

    var lastActivityDate: Date? {
        lastActivity > 0 ? dateFromMicroseconds(lastActivity) : nil
    }
}

// MARK: - Messages

/// `message`: one row of the history, as `message history` returns it and
/// as `message New`/`Edited` carry it.
struct TackyMessage: Equatable, Sendable, Identifiable {
    /// Microseconds; the row's key within a chat.
    let timestamp: Int64
    /// Set when the server echoed a pending send under a new stamp.
    let newTimestamp: Int64
    let isOutgoing: Bool
    let edited: Bool
    let editedTimestamp: Int64
    let retracted: Bool
    let replyToTimestamp: Int64
    /// emoji → who reacted, and whether we did.
    let reactions: [String: TackyReaction]
    let content: TackyMessageContent?
    /// `sent`, `delivered`, `read`, `failed`, `pending`, `""`.
    let serverStatus: String
    let remoteStatus: String
    let failReason: String
    let error: String
    /// `omemo` for an encrypted row, `""` for plain.
    let encryption: String
    /// The chat, when the row says it.
    let jid: String
    /// The sender as stored: bare in a 1:1, `room/nick` in a group chat.
    let fromJID: String
    let nick: String
    let ownID: String
    let serverID: String
    let originID: String
    let thread: String
    let replyBody: String
    let replyAuthorJID: String
    let replyID: String
    let replyTo: String
    let forwardAuthor: String
    /// Seconds, not microseconds.
    let forwardDate: Int64
    let forwardFrom: String
    let styled: JSONValue
    let raw: JSONValue

    var id: Int64 { timestamp }

    init(_ value: JSONValue) {
        timestamp = value["timestamp"].int64Value
        newTimestamp = value["newtimestamp"].int64Value
        isOutgoing = value["is_outgoing"].boolValue
        edited = value["edited"].boolValue
        editedTimestamp = value["edited_ts"].int64Value
        retracted = value["retracted"].boolValue
        replyToTimestamp = value["reply_to_ts"].int64Value
        reactions = TackyReaction.parse(value["reactions"])
        content = value["content"].object == nil ? nil : TackyMessageContent(value["content"])
        serverStatus = value["server_status"].stringValue
        remoteStatus = value["remote_status"].stringValue
        failReason = value["fail_reason"].stringValue
        error = value["error"].stringValue
        encryption = value["encryption"].stringValue
        jid = value["jid"].stringValue
        fromJID = value["from_jid"].stringValue
        nick = value["nick"].stringValue
        ownID = value["own_id"].stringValue
        serverID = value["server_id"].stringValue
        originID = value["origin_id"].stringValue
        thread = value["thread"].stringValue
        replyBody = value["reply_body"].stringValue
        replyAuthorJID = value["reply_author_jid"].stringValue
        replyID = value["reply_id"].stringValue
        replyTo = value["reply_to"].stringValue
        forwardAuthor = value["forward_author"].stringValue
        forwardDate = value["forward_date"].int64Value
        forwardFrom = value["forward_from"].stringValue
        styled = value["styled"]
        raw = value
    }

    var date: Date {
        dateFromMicroseconds(timestamp)
    }

    /// The text a bubble shows: a `text` content's body, a `media` one's
    /// caption, nothing for a tombstone or a call (`ChatModel::bodyOf`).
    var body: String {
        guard !retracted, let content, content.type != .call else { return "" }
        return content.type == .media ? content.caption : content.body
    }

    var attachments: [TackyAttachment] {
        guard !retracted, let content else { return [] }
        return content.attachments
    }

    var call: TackyCallLog? {
        guard !retracted, let content, content.type == .call else { return nil }
        return TackyCallLog(content)
    }

    var isForward: Bool {
        !forwardAuthor.isEmpty || !forwardFrom.isEmpty
    }

    var isFailed: Bool {
        serverStatus == "failed"
    }

    var isEncrypted: Bool {
        encryption == "omemo"
    }
}

struct TackyReaction: Equatable, Sendable {
    let reactors: [String]
    let mine: Bool

    static func parse(_ value: JSONValue) -> [String: TackyReaction] {
        var out: [String: TackyReaction] = [:]
        for (emoji, entry) in value.objectValue {
            out[emoji] = TackyReaction(reactors: entry["reactors"].stringArray, mine: entry["mine"].boolValue)
        }
        return out
    }
}

enum TackyContentType: String, Equatable, Sendable {
    case text
    case media
    case call
}

struct TackyMessageContent: Equatable, Sendable {
    let type: TackyContentType
    let body: String
    let caption: String
    let attachments: [TackyAttachment]
    /// Search hits: code-point offsets into the shown text.
    let matches: [(offset: Int, length: Int)]
    // `call` only.
    let state: String
    let direction: String
    let durationMilliseconds: Int64
    let video: Bool
    let sid: String
    let reason: String

    init(_ value: JSONValue) {
        type = TackyContentType(rawValue: value["type"].stringValue) ?? .text
        body = value["body"].stringValue
        caption = value["caption"].stringValue
        attachments = value["attachments"].arrayValue.map(TackyAttachment.init)
        matches = value["matches"].arrayValue.map { ($0["offset"].intValue, $0["length"].intValue) }
        state = value["state"].stringValue
        direction = value["direction"].stringValue
        durationMilliseconds = value["duration_ms"].int64Value
        video = value["video"].boolValue
        sid = value["sid"].stringValue
        reason = value["lockedBy"].stringValue
    }

    static func == (lhs: TackyMessageContent, rhs: TackyMessageContent) -> Bool {
        lhs.type == rhs.type && lhs.body == rhs.body && lhs.caption == rhs.caption
            && lhs.attachments == rhs.attachments
            && lhs.matches.map(\.offset) == rhs.matches.map(\.offset)
            && lhs.matches.map(\.length) == rhs.matches.map(\.length)
            && lhs.state == rhs.state && lhs.direction == rhs.direction
            && lhs.durationMilliseconds == rhs.durationMilliseconds && lhs.video == rhs.video
            && lhs.sid == rhs.sid && lhs.reason == rhs.reason
    }
}

/// A call that ended, as its history row records it (`content.type == "call"`).
struct TackyCallLog: Equatable, Sendable {
    enum State: String, Sendable {
        case ended
        case missed
        case declined
        case unanswered
        case failed
        case otherDevice = "other_device"
    }

    let state: State
    let outgoing: Bool
    let durationMilliseconds: Int64
    let video: Bool
    let sid: String
    let reason: String

    init(_ content: TackyMessageContent) {
        state = State(rawValue: content.state) ?? .ended
        outgoing = content.direction == "out"
        durationMilliseconds = content.durationMilliseconds
        video = content.video
        sid = content.sid
        reason = content.reason
    }
}

struct TackyAttachment: Equatable, Sendable {
    let url: String
    let path: String
    /// `image`, `video`, `audio`, `file`, as the backend typed it.
    let type: String
    let name: String
    let size: Int64
    let mime: String
    /// A `data:` URI for the XEP-0264 thumbnail the message carried, or `""`.
    let thumb: String
    let thumbWidth: Int
    let thumbHeight: Int
    /// `voice`, `video_note`, `sticker`, or `""`.
    let kind: String
    let durationMilliseconds: Int64
    /// XEP-0491: the WebXDC instance this attachment is, `""` for any other file.
    let webxdc: String
    let document: String
    let summary: String
    let serial: Int
    let hash: String
    let localPath: String
    let thumbPath: String
    let encrypted: Bool
    let hasThumb: Bool
    let downloaded: Bool

    init(_ value: JSONValue) {
        url = value["url"].stringValue
        path = value["path"].stringValue
        type = value["type"].stringValue
        name = value["name"].stringValue
        size = value["size"].int64Value
        mime = value["mime"].stringValue
        thumb = value["thumb"].stringValue
        thumbWidth = value["thumb_width"].intValue
        thumbHeight = value["thumb_height"].intValue
        kind = value["kind"].stringValue
        durationMilliseconds = value["duration"].int64Value
        webxdc = value["webxdc"].stringValue
        document = value["document"].stringValue
        summary = value["summary"].stringValue
        serial = value["serial"].intValue
        hash = value["hash"].stringValue
        localPath = value["localpath"].stringValue
        thumbPath = value["thumbpath"].stringValue
        encrypted = value["encrypted"].boolValue
        hasThumb = value["hasthumb"].boolValue
        downloaded = value["downloaded"].boolValue
    }

    /// An `aesgcm://` share (XEP-0454): the bytes are AES-GCM under the key in the fragment.
    var isEncryptedShare: Bool {
        url.lowercased().hasPrefix("aesgcm://")
    }

    /// The HTTPS form of the URL, with an `aesgcm://` share's fragment kept off.
    var httpsURL: URL? {
        if isEncryptedShare {
            let rest = url.dropFirst("aesgcm://".count)
            let withoutFragment = rest.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            return URL(string: "https://" + withoutFragment)
        }
        return URL(string: url)
    }

    var isImage: Bool { type == "image" || mime.lowercased().hasPrefix("image/") || kind == "sticker" }
    var isVideo: Bool { kind == "video_note" || type == "video" || mime.lowercased().hasPrefix("video/") }
    var isAudio: Bool { kind == "voice" || type == "audio" || mime.lowercased().hasPrefix("audio/") }
    var isVoiceNote: Bool { kind == "voice" || (isAudio && durationMilliseconds > 0) }
    var isVideoNote: Bool { kind == "video_note" }
    var isSticker: Bool { kind == "sticker" }
    var isWebxdc: Bool { !webxdc.isEmpty }
}

/// `message goto` / `gotoReply`.
struct GotoResult: Equatable, Sendable {
    let messages: [TackyMessage]
    /// The stamp landed on; 0 when the target was not found.
    let anchor: Int64
    let boundedBefore: Bool
    let boundedAfter: Bool

    init(_ value: JSONValue) {
        messages = value["messages"].arrayValue.map(TackyMessage.init)
        anchor = value["anchor"].int64Value
        boundedBefore = value["bounded_before"].boolValue
        boundedAfter = value["bounded_after"].boolValue
    }
}

/// `message search`.
struct SearchPage: Equatable, Sendable {
    let messages: [TackyMessage]
    let chatJIDs: [String]
    let last: Int64
    let lastChatJID: String
    let complete: Bool
    let error: Bool
    /// The archive cannot search (no full-text MAM): an empty page that
    /// means "ask elsewhere", not "nothing matched".
    let unsupported: Bool

    init(_ value: JSONValue) {
        let rows = value["messages"].arrayValue
        messages = rows.map(TackyMessage.init)
        chatJIDs = rows.map { $0["chat_jid"].stringValue }
        last = value["last"].int64Value
        lastChatJID = value["last_chat_jid"].stringValue
        complete = value["complete"].boolValue
        error = value["error"].boolValue
        unsupported = value["unsupported"].boolValue
    }
}

/// `message uploadSlot`: a XEP-0363 slot and whether to encrypt into it.
struct UploadSlot: Equatable, Sendable {
    let putURL: String
    let getURL: String
    /// Name/value pairs the PUT must carry.
    let headers: [(name: String, value: String)]
    let maxFileSize: Int64
    let encrypt: Bool

    init(_ value: JSONValue) {
        putURL = value["put_url"].stringValue
        getURL = value["get_url"].stringValue
        let flat = value["headers"].stringArray
        var pairs: [(String, String)] = []
        var index = 0
        while index + 1 < flat.count {
            pairs.append((flat[index], flat[index + 1]))
            index += 2
        }
        headers = pairs
        maxFileSize = value["max_file_size"].int64Value
        encrypt = value["encrypt"].boolValue
    }

    static func == (lhs: UploadSlot, rhs: UploadSlot) -> Bool {
        lhs.putURL == rhs.putURL && lhs.getURL == rhs.getURL && lhs.maxFileSize == rhs.maxFileSize
            && lhs.encrypt == rhs.encrypt && lhs.headers.map(\.name) == rhs.headers.map(\.name)
            && lhs.headers.map(\.value) == rhs.headers.map(\.value)
    }
}

// MARK: - Roster and presence

/// `roster_item`.
struct RosterItem: Equatable, Sendable, Identifiable {
    let jid: String
    let name: String
    /// `none`, `to`, `from`, `both`.
    let subscription: String
    /// `subscribe` while our own request is unanswered.
    let ask: String
    let approved: Bool
    let groups: [String]

    var id: String { jid }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        name = value["name"].stringValue
        subscription = value["subscription"].stringValue
        ask = value["ask"].stringValue
        approved = value["approved"].boolValue
        groups = value["groups"].stringArray
    }
}

/// `presence`, one resource's or the best one's.
struct TackyPresence: Equatable, Sendable {
    /// `""` (available), `chat`, `away`, `xa`, `dnd`; `unavailable` when offline.
    let show: String
    let status: String
    let priority: Int
    let idleSince: Int64
    let clientName: String
    let clientVersion: String
    let features: [String]
    let raw: JSONValue

    init(_ value: JSONValue) {
        show = value["show"].stringValue
        status = value["status"].stringValue
        priority = value["priority"].intValue
        idleSince = value["idle_since"].int64Value
        clientName = value["client"]["name"].stringValue
        clientVersion = value["client"]["version"].stringValue
        features = value["client"]["features"].stringArray
        raw = value
    }

    var isOnline: Bool {
        !raw.isNull && show != "unavailable" && show != "offline"
    }
}

/// `vcard fetch` / `vcard get`.
struct VCardInfo: Equatable, Sendable {
    let fullName: String
    let given: String
    let family: String
    let nickname: String
    let fetched: Bool

    init(_ value: JSONValue) {
        fullName = value["fn"].stringValue
        given = value["given"].stringValue
        family = value["family"].stringValue
        nickname = value["nickname"].stringValue
        fetched = value["fetched"].bool ?? true
    }
}

// MARK: - OMEMO

/// `omemo_trust`: one row of the trust list.
struct OmemoTrustRow: Equatable, Sendable, Identifiable {
    let device: Int
    let active: Bool
    let fingerprint: String
    let newFingerprint: String
    /// `trusted`, `untrusted`, `undecided`, `compromised`, `blind`.
    let trust: String
    let label: String

    var id: Int { device }

    init(_ value: JSONValue) {
        device = value["device"].intValue
        active = value["active"].boolValue
        fingerprint = value["fingerprint"].stringValue
        newFingerprint = value["new_fingerprint"].stringValue
        trust = value["trust"].stringValue
        label = value["label"].stringValue
    }
}

// MARK: - Calls

/// `call_row`: a call in flight, as `calls list` reports it.
struct CallRow: Equatable, Sendable, Identifiable {
    let sid: String
    let peer: String
    /// `incoming` / `outgoing` (calls.tcl `list`).
    let direction: String
    let state: String
    let peerRinging: Bool
    let videoLocal: Bool
    let videoRemote: Bool
    let raw: JSONValue

    var id: String { sid }

    init(_ value: JSONValue) {
        sid = value["sid"].stringValue
        peer = value["peer"].stringValue
        direction = value["direction"].stringValue
        state = value["state"].stringValue
        peerRinging = value["peer_ringing"].boolValue
        videoLocal = value["video_local"].boolValue
        videoRemote = value["video_remote"].boolValue
        raw = value
    }
}

// MARK: - Forms (XEP-0004)

struct DataFormOption: Equatable, Sendable {
    let label: String
    let value: String
}

struct DataFormField: Equatable, Sendable, Identifiable {
    let variable: String
    let type: String
    let label: String
    let description: String
    let required: Bool
    let values: [String]
    let options: [DataFormOption]
    /// XEP-0221: the CAPTCHA's `cid` and media type, when the field has one.
    let mediaCID: String
    let mediaType: String

    var id: String { variable }

    init(_ value: JSONValue) {
        variable = value["var"].stringValue.isEmpty ? value["name"].stringValue : value["var"].stringValue
        type = value["type"].stringValue
        label = value["label"].stringValue
        description = value["desc"].stringValue
        required = value["required"].boolValue
        values = value["value"].stringArray
        options = value["options"].arrayValue.map {
            DataFormOption(label: $0["label"].stringValue, value: $0["value"].stringValue)
        }
        mediaCID = value["media"]["cid"].stringValue
        mediaType = value["media"]["type"].stringValue
    }

    var isHidden: Bool { type == "hidden" }
    var isMulti: Bool { type.hasSuffix("-multi") }
    var isBoolean: Bool { type == "boolean" }
    var isPassword: Bool { type == "text-private" }
}

/// `form`: as `register form`, `search form` and `adhoc execute` return it.
struct DataForm: Equatable, Sendable {
    let type: String
    let title: String
    let instructions: String
    let fields: [DataFormField]
    /// The form as received, sent back whole where a method takes `form`.
    let raw: JSONValue

    init(_ value: JSONValue) {
        type = value["type"].stringValue
        title = value["title"].stringValue
        instructions = value["instructions"].stringValue
        fields = value["fields"].arrayValue.map(DataFormField.init)
        raw = value
    }
}

// MARK: - Services and capabilities

/// `service`: one row of `search services`.
struct TackyService: Equatable, Sendable, Identifiable {
    let jid: String
    let name: String
    let category: String
    let type: String
    let features: [String]
    let identities: [(category: String, type: String, name: String)]

    var id: String { jid }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        name = value["name"].stringValue
        category = value["category"].stringValue
        type = value["type"].stringValue
        features = value["features"].stringArray
        identities = value["identities"].arrayValue.map {
            ($0["category"].stringValue, $0["type"].stringValue, $0["name"].stringValue)
        }
    }

    static func == (lhs: TackyService, rhs: TackyService) -> Bool {
        lhs.jid == rhs.jid && lhs.name == rhs.name && lhs.category == rhs.category && lhs.type == rhs.type
            && lhs.features == rhs.features && lhs.identities.map(\.category) == rhs.identities.map(\.category)
            && lhs.identities.map(\.type) == rhs.identities.map(\.type)
    }

    var isDirectory: Bool { features.contains("jabber:iq:search") }
    var isGateway: Bool { category == "gateway" || identities.contains { $0.category == "gateway" } }
}

/// `caps serverIdentities` rows.
struct ServerIdentity: Equatable, Sendable {
    let category: String
    let type: String
    let name: String

    init(_ value: JSONValue) {
        category = value["category"].stringValue
        type = value["type"].stringValue
        name = value["name"].stringValue
    }
}

/// `caps softwareVersion {acc, to}`.
struct SoftwareVersion: Equatable, Sendable {
    let name: String
    let version: String
    let os: String
    let error: Bool

    init(_ value: JSONValue) {
        name = value["name"].stringValue
        version = value["version"].stringValue
        os = value["os"].stringValue
        error = value["error"].boolValue
    }
}

// MARK: - WebXDC

/// `webxdc self {acc, chat}`.
struct WebxdcSelf: Equatable, Sendable {
    let address: String
    let name: String
    let stable: Bool

    init(_ value: JSONValue) {
        address = value["addr"].stringValue
        name = value["name"].stringValue
        stable = value["stable"].bool ?? true
    }
}

/// `webxdc_update`.
struct WebxdcUpdate: Equatable, Sendable {
    let serial: Int
    let timestamp: Int64
    let isOwn: Bool
    /// The update's JSON payload, as text.
    let payload: String
    let info: String
    let document: String
    let summary: String
    let sender: String

    init(_ value: JSONValue) {
        serial = value["serial"].intValue
        timestamp = value["timestamp"].int64Value
        isOwn = value["is_own"].boolValue
        let payloadValue = value["payload"]
        payload = payloadValue.string ?? (payloadValue.isNull ? "" : payloadValue.serialized())
        info = value["info"].stringValue
        document = value["document"].stringValue
        summary = value["summary"].stringValue
        sender = value["sender"].stringValue
    }
}

/// `webxdc info` / `webxdc extract`: the manifest and the files.
struct WebxdcInfo: Equatable, Sendable {
    let name: String
    /// A `data:` URI, or `""`.
    let icon: String
    let hasIndex: Bool
    let files: [String]
    let size: Int64
    let sourceCodeURL: String
    let raw: JSONValue

    init(_ value: JSONValue) {
        let manifest = value["manifest"]
        let wireName = value["name"].stringValue
        name = wireName.isEmpty ? manifest["name"].stringValue : wireName
        icon = value["icon"].stringValue
        hasIndex = value["has_index"].boolValue
        files = value["files"].stringArray
        size = value["size"].int64Value
        let wireSource = value["source_code_url"].stringValue
        sourceCodeURL = wireSource.isEmpty ? manifest["source_code_url"].stringValue : wireSource
        raw = value
    }
}
