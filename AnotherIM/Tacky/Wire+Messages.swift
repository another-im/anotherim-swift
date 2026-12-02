import Foundation
import Synchronization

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
    /// An edited or retracted row whose earlier forms libtacky kept: `message revisions` lists them.
    let hasHistory: Bool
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
    /// OMEMO this device could not read: `run` on a day's run row (content
    /// `unreadable`), `not_for_us` or `crypto` on a single placeholder that
    /// arrived live; `""` on every other row.
    let unreadable: String
    /// The chat, when the row says it.
    let jid: String
    /// The sender as stored: bare in a 1:1, `room/nick` in a group chat.
    let fromJID: String
    /// The author's nick in a room, from `from_jid` when the row does not say it.
    let nick: String
    let ownID: String
    /// The row's own id (since 1.2.0), what `message delete` takes.
    let rowID: String
    let serverID: String
    let originID: String
    let thread: String
    let replyBody: String
    /// What the quoted row is when it is a file (`image`, `video`, `audio`,
    /// `voice`, `video_note`, `file`, `sticker`), `""` for words: libtacky
    /// quotes a file by its caption or name in `replyBody`, never its URL.
    let replyKind: String
    let replyAuthorJID: String
    let replyID: String
    let replyTo: String
    let forwardAuthor: String
    /// Seconds, not microseconds.
    let forwardDate: Int64
    let forwardFrom: String
    /// XEP-0421: the room's stable id for the author, `""` outside a room or where it does not vouch.
    let occupantID: String
    /// XEP-0372 references, offsets in code points into `body`.
    let mentions: [TackyTypes.Mention]
    /// Whether the row names us, as libtacky decided when it arrived: the
    /// rules notifications and `unread_mentions` follow (noping, a role
    /// mention only from a moderator, our nick in the text).
    let mentionsMe: Bool
    /// The link previews the sender attached (XEP-0511), as the cards under
    /// the words draw them (`LinkPreviewRules.shown`); none on a tombstone.
    let linkPreviews: [TackyLinkPreview]
    let styled: JSONValue
    /// The disappearing-messages timer (XEP-0466) it came or went under, in seconds; 0 for none.
    let ttl: Int
    /// When its time ends, in microseconds; 0 while the count has not started.
    let expiresAt: Int64
    let raw: JSONValue
    /// Which reading of the wire this is: a copy of the same one has the
    /// same, and every field is a `let`, so equal revisions are equal rows
    /// without a field compared (`==`).
    private let revision: UInt64

    var id: Int64 { timestamp }

    private static let revisions = Atomic<UInt64>(0)

    init(_ value: JSONValue) {
        revision = Self.revisions.add(1, ordering: .relaxed).newValue
        timestamp = value["timestamp"].int64Value
        newTimestamp = value["newtimestamp"].int64Value
        isOutgoing = value["is_outgoing"].boolValue
        edited = value["edited"].boolValue
        editedTimestamp = value["edited_ts"].int64Value
        retracted = value["retracted"].boolValue
        hasHistory = value["has_history"].boolValue
        replyToTimestamp = value["reply_to_ts"].int64Value
        reactions = TackyReaction.parse(value["reactions"])
        content = value["content"].object == nil ? nil : TackyMessageContent(value["content"])
        serverStatus = value["server_status"].stringValue
        remoteStatus = value["remote_status"].stringValue
        failReason = value["fail_reason"].stringValue
        error = value["error"].stringValue
        encryption = value["encryption"].stringValue
        unreadable = value["unreadable"].stringValue
        jid = value["jid"].stringValue
        fromJID = value["from_jid"].stringValue
        // libtacky's rows leave `nick` unset: in a room the author is
        // from_jid's resource (`room/nick`; bare in a 1:1).
        let ownNick = value["nick"].stringValue
        nick = ownNick.isEmpty && value["chat_jid"].stringValue.hasSuffix("?join")
            ? RoomAddress.nick(ofOccupant: fromJID) ?? ""
            : ownNick
        ownID = value["own_id"].stringValue
        rowID = value["id"].stringValue
        serverID = value["server_id"].stringValue
        originID = value["origin_id"].stringValue
        thread = value["thread"].stringValue
        replyBody = value["reply_body"].stringValue
        replyKind = value["reply_kind"].stringValue
        replyAuthorJID = value["reply_author_jid"].stringValue
        replyID = value["reply_id"].stringValue
        replyTo = value["reply_to"].stringValue
        forwardAuthor = value["forward_author"].stringValue
        forwardDate = value["forward_date"].int64Value
        forwardFrom = value["forward_from"].stringValue
        occupantID = value["occupant_id"].stringValue
        mentions = value["mentions"].arrayValue.map(TackyTypes.Mention.init(fromWire:))
        mentionsMe = value["mentions_me"].boolValue
        linkPreviews = retracted || value["link_metadata"].isNull ? [] : LinkPreviewRules.shown(
            body: content.map { $0.type == .media ? $0.caption : $0.body } ?? "", list: value["link_metadata"]
        )
        styled = value["styled"]
        ttl = value["ttl"].intValue
        expiresAt = value["expires_at"].int64Value
        raw = value
    }

    var date: Date {
        dateFromMicroseconds(timestamp)
    }

    /// Sent or received under a disappearing-messages timer.
    var isDisappearing: Bool {
        ttl > 0 || expiresAt > 0
    }

    /// A tombstone's words: one whose timer ended disappeared, any other was deleted.
    var retractedWords: String {
        isDisappearing
            ? String(localized: "Chat.message.disappeared", defaultValue: "Message disappeared")
            : String(localized: .chatMessageDeleted)
    }

    /// Whether the row is a day's run of unreadable OMEMO messages rather
    /// than something said (anotherim-js `unreadableRun`).
    var isUnreadableRun: Bool {
        unreadable == "run" || content?.type == .unreadable
    }

    /// Whether the row is a notice libtacky wrote into the chat rather than
    /// something anyone said: `omemo_session`, the subscription notices, a
    /// members-only room's `muc_membership`, and any notice of a kind this
    /// app does not know (`isUnknownNotice`). Drawn as one centred line,
    /// never as a bubble.
    var isNotice: Bool {
        switch content?.type {
        case .omemoSession, .subscriptionRequest, .subscriptionApproved, .subscriptionAccepted, .mucMembership:
            return true

        default:
            // a timer's change and a pin's line are told on our own side too
            return content?.wireType == "ephemeral_timer" || content?.wireType == ChatPinsModel.lineType || isUnknownNotice
        }
    }

    /// A notice of a kind this app does not know yet (anotherim-js
    /// `isUnknownNotice`): a row nobody sent (`from_jid` empty, as libtacky
    /// writes its notices), not ours, with a content type none of ours, from
    /// a libtacky ahead of the app (`mtproto_ttl`, `ephemeral_timer`,
    /// `mls_channel`, `mls_stranger`, whatever comes next). Drawn as a
    /// centred line with libtacky's English `body`, never as a bubble with no
    /// sender (the user, 2026-11-24: a build that drew 1.3.0's
    /// `muc_membership` that way showed "glados@another.im joined" as a
    /// stranger's message). `poll` and `service` are a sender's and stay
    /// bubbles with their fallback text.
    var isUnknownNotice: Bool {
        guard let content, content.type == .other, !isOutgoing, fromJID.isEmpty else { return false }
        return !TackyContentType.senderKinds.contains(content.wireType)
    }

    /// A members-only room's change in who belongs (`muc_membership`,
    /// libtacky 1.3.0), nil for any other row.
    var membership: TackyMembership? {
        guard !retracted, content?.type == .mucMembership else { return nil }
        return TackyMembership(raw["content"])
    }

    /// The text a bubble shows: a `text` content's body, a `media` one's
    /// caption, nothing for a tombstone or a call (`ChatModel::bodyOf`).
    var body: String {
        // `invite`, `call_invite` and kinds not drawn here carry their text in `body` too.
        guard !retracted, let content, content.type != .call else { return "" }
        return content.type == .media ? content.caption : content.body
    }

    /// A room invite (`content.type == "invite"`), answered with `muc accept_invite` / `decline_invite`.
    var invite: TackyRoomInvite? {
        guard !retracted, let content, content.type == .invite else { return nil }
        return TackyRoomInvite(content)
    }

    /// A group-call invite (`content.type == "call_invite"`), answered with `groupcall join` / `decline`.
    var callInvite: TackyCallInvite? {
        guard !retracted, let content, content.type == .callInvite else { return nil }
        return TackyCallInvite(content)
    }

    /// A sticker row's file is marked a sticker (`kind`), so whatever draws
    /// or fetches it treats it as one.
    var attachments: [TackyAttachment] {
        guard !retracted, let content else { return [] }
        guard isSticker else { return content.attachments }
        return content.attachments.map { attachment in
            var sticker = attachment
            sticker.kind = "sticker"
            return sticker
        }
    }

    /// XEP-0449: the row is a sticker (`sticker` 1, libtacky 1.0.6), its
    /// attachment the picture and its body the sticker's text, an emoji
    /// most often (anotherim-js `Message.sticker`).
    var isSticker: Bool {
        raw["sticker"].boolValue
    }

    /// A sticker row's pack, as `stickers fetch_pack` and `import_pack` take
    /// it (`sticker_pack_uri`, libtacky 1.0.8); `""` when it named none.
    var stickerPackURI: String {
        raw["sticker_pack_uri"].stringValue
    }

    /// A file (or album) whose words are a caption under it, set with
    /// `message set_caption`; a sticker has none.
    /// Words someone said and still stand: not a tombstone, not a logged call. What a reply, a reaction,
    /// an edit, a forward, a pin or a moderation can act on.
    var isLiveWords: Bool {
        !retracted && call == nil
    }

    var isCaptioned: Bool {
        content?.type == .media && !attachments.isEmpty && !attachments.contains(where: \.isSticker)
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

    /// A room moderator's retraction (XEP-0425): who, as the room names them
    /// (`room/nick`), set on the row when `message Retracted` said so.
    var moderatedBy: String {
        raw["moderated_by"].stringValue
    }

    /// The moderator's reason: as the live `Retracted` put it on the row, or
    /// as libtacky keeps it on the tombstone since 1.2.6 (`retract_reason`),
    /// so it is still there after a reload or a catch-up.
    var moderationReason: String {
        let live = raw["moderation_reason"].stringValue
        return live.isEmpty ? raw["retract_reason"].stringValue : live
    }

    /// Every field a row is drawn from, but not the wire trees (`raw`,
    /// `styled`) they were read from: the chat list's diff compares the rows
    /// on every change, and walking both JSON trees of every row made that
    /// the costliest thing an event did. The two fields drawn from `raw`
    /// alone are compared on their own. Two copies of one reading are equal
    /// at once.
    static func == (lhs: TackyMessage, rhs: TackyMessage) -> Bool {
        // A row the window still holds as it was read: the diff's common case.
        if lhs.revision == rhs.revision { return true }
        return lhs.timestamp == rhs.timestamp && lhs.newTimestamp == rhs.newTimestamp && lhs.isOutgoing == rhs.isOutgoing
            && lhs.edited == rhs.edited && lhs.editedTimestamp == rhs.editedTimestamp && lhs.retracted == rhs.retracted
            && lhs.hasHistory == rhs.hasHistory && lhs.replyToTimestamp == rhs.replyToTimestamp
            && lhs.serverStatus == rhs.serverStatus && lhs.remoteStatus == rhs.remoteStatus && lhs.failReason == rhs.failReason
            && lhs.error == rhs.error && lhs.encryption == rhs.encryption && lhs.unreadable == rhs.unreadable
            && lhs.jid == rhs.jid && lhs.fromJID == rhs.fromJID && lhs.nick == rhs.nick && lhs.ownID == rhs.ownID && lhs.rowID == rhs.rowID
            && lhs.serverID == rhs.serverID && lhs.originID == rhs.originID && lhs.thread == rhs.thread
            && lhs.replyBody == rhs.replyBody && lhs.replyKind == rhs.replyKind && lhs.replyAuthorJID == rhs.replyAuthorJID
            && lhs.replyID == rhs.replyID && lhs.replyTo == rhs.replyTo && lhs.forwardAuthor == rhs.forwardAuthor
            && lhs.forwardDate == rhs.forwardDate && lhs.forwardFrom == rhs.forwardFrom && lhs.occupantID == rhs.occupantID
            && lhs.mentionsMe == rhs.mentionsMe && lhs.reactions == rhs.reactions && lhs.content == rhs.content
            && lhs.mentions == rhs.mentions && lhs.moderatedBy == rhs.moderatedBy && lhs.moderationReason == rhs.moderationReason
            && lhs.linkPreviews == rhs.linkPreviews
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
    case invite
    case callInvite = "call_invite"
    /// A day's run of OMEMO messages this device could not read (the row's
    /// `unreadable` is `run`): `count`, `notForUs`, `crypto` say how many.
    case unreadable
    /// A notice libtacky writes into the chat (1.0.0-beta4): an OMEMO 0.3
    /// session came into being with a device of the chat where OMEMO 2 was
    /// possible, under the chat's `auto` mode. No sender (`from_jid` empty),
    /// never unread or notified; `body` is libtacky's English line.
    case omemoSession = "omemo_session"
    /// A contact request and its answer, notices libtacky 1.2.23 writes into
    /// the contact's chat (the user's ruling of 2026-11-18): their request
    /// with its line, our accepting it, their accepting ours. Unlike the
    /// others these date and preview the chat; `body` is libtacky's line.
    case subscriptionRequest = "subscription_request"
    case subscriptionApproved = "subscription_approved"
    case subscriptionAccepted = "subscription_accepted"
    /// A shared place and a shared contact (libtacky 1.1.5), drawn as cards (`TackyContentCard`).
    case location
    case contact
    /// A members-only room's change in who belongs (libtacky 1.3.0, module
    /// `muc`): a notice libtacky writes into the room's chat, never unread,
    /// notified or the chat's preview; `TackyMembership` reads its fields.
    case mucMembership = "muc_membership"
    /// A kind this app does not draw (`poll`, `service`, …): its `body` is the
    /// fallback text. A sender's (`senderKinds`) is a bubble; any other with
    /// no sender is a notice (`TackyMessage.isUnknownNotice`).
    case other

    /// The kinds drawn as `.other` that a sender wrote, which stay bubbles
    /// with their fallback text whatever the row's `from_jid` says.
    static let senderKinds: Set<String> = ["poll", "service"]
}

/// A members-only room's change in who belongs (`muc_membership`, libtacky
/// 1.3.0; since 1.3.0-rc4 a MUX room's joins, leaves and nick changes too):
/// `kind` is `joined`, `left`, `removed`, `banned` or `renamed`; `name` is
/// what libtacky calls the person (since libtacky 1.3.0-rc4: the roster's
/// name, else the nick, else their XEP-0172 or vCard name), `nick`
/// the room's nick (the old one for `renamed`), `jid` the real bare JID
/// where the room says it, `body` libtacky's English line.
struct TackyMembership: Equatable, Sendable {
    let kind: String
    let name: String
    let nick: String
    let newNick: String
    let jid: String
    let body: String

    init(_ value: JSONValue) {
        kind = value["kind"].stringValue
        name = value["name"].stringValue
        nick = value["nick"].stringValue
        newNick = value["new_nick"].stringValue
        jid = value["jid"].stringValue
        body = value["body"].stringValue
    }

    /// The person as the line names them (anotherim-js `membershipName`):
    /// libtacky's `name`, else the room's nick, else the JID's local part. A
    /// nick change reads by the nicks ("carol is now Caz"), as libtacky's
    /// body does since 1.3.0-rc4: the old nick before its `name`.
    var person: String {
        if kind == "renamed", !nick.isEmpty { return nick }
        if !name.isEmpty { return name }
        if !nick.isEmpty { return nick }
        let local = JIDText.localpart(jid)
        return local.isEmpty ? jid : local
    }
}

struct TackyMessageContent: Equatable, Sendable {
    let type: TackyContentType
    /// The type as the wire spelled it, for a kind drawn as `.other`.
    let wireType: String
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
    // `invite` and `call_invite`.
    let room: String
    let inviter: String
    // `call_invite` only.
    let inviteID: String
    let active: Bool
    /// `nil` while the call's room has not answered.
    let live: Bool?
    /// An invite to a MUC2 voice channel (libtacky 1.3, XEP-0482 with
    /// `<voice channel/>`): `room` is the channel.
    let voice: Bool
    // `unreadable` only: how many messages of the day this device could not
    // read, how many of them were not encrypted for it, how many were and
    // would not decrypt, and the oldest and newest stamp counted.
    let count: Int
    let notForUs: Int
    let crypto: Int
    let firstTimestamp: Int64
    let lastTimestamp: Int64
    /// `location` and `contact`: what their cards draw.
    let card: TackyContentCard?

    init(_ value: JSONValue) {
        let wireType = value["type"].stringValue
        type = wireType.isEmpty ? .text : (TackyContentType(rawValue: wireType) ?? .other)
        self.wireType = wireType
        body = value["body"].stringValue
        caption = value["caption"].stringValue
        attachments = value["attachments"].arrayValue.map(TackyAttachment.init)
        matches = value["matches"].arrayValue.map { ($0["offset"].intValue, $0["length"].intValue) }
        state = value["state"].stringValue
        direction = value["direction"].stringValue
        durationMilliseconds = value["duration_ms"].int64Value
        video = value["video"].boolValue
        sid = value["sid"].stringValue
        reason = value["reason"].stringValue
        room = value["room"].stringValue
        inviter = value["inviter"].stringValue
        inviteID = value["id"].stringValue
        active = value["active"].boolValue
        // `.null` reads as false through `bool`: absent means "not asked yet", not "over".
        live = value["live"].isNull ? nil : value["live"].bool
        voice = value["voice"].boolValue
        notForUs = value["not_for_us"].intValue
        crypto = value["crypto"].intValue
        // `unknown_sender` (since libtacky 1.0.0-alpha12) is the third part of `count`.
        count = value["count"].isNull ? notForUs + crypto + value["unknown_sender"].intValue : value["count"].intValue
        firstTimestamp = value["first_ts"].int64Value
        lastTimestamp = value["last_ts"].int64Value
        card = TackyContentCard(type: type, value)
    }

    static func == (lhs: TackyMessageContent, rhs: TackyMessageContent) -> Bool {
        lhs.type == rhs.type && lhs.wireType == rhs.wireType && lhs.body == rhs.body && lhs.caption == rhs.caption
            && lhs.attachments == rhs.attachments
            && lhs.matches.map(\.offset) == rhs.matches.map(\.offset)
            && lhs.matches.map(\.length) == rhs.matches.map(\.length)
            && lhs.state == rhs.state && lhs.direction == rhs.direction
            && lhs.durationMilliseconds == rhs.durationMilliseconds && lhs.video == rhs.video
            && lhs.sid == rhs.sid && lhs.reason == rhs.reason
            && lhs.room == rhs.room && lhs.inviter == rhs.inviter && lhs.inviteID == rhs.inviteID
            && lhs.active == rhs.active && lhs.live == rhs.live && lhs.voice == rhs.voice
            && lhs.count == rhs.count && lhs.notForUs == rhs.notForUs && lhs.crypto == rhs.crypto
            && lhs.firstTimestamp == rhs.firstTimestamp && lhs.lastTimestamp == rhs.lastTimestamp
            && lhs.card == rhs.card
    }
}

/// A stored room invite (`content.type == "invite"`).
struct TackyRoomInvite: Equatable, Sendable {
    enum State: String, Sendable {
        case pending
        case joined
        case declined
    }

    /// The room's bare JID; its chat is `room?join`.
    let room: String
    /// Who invites, bare; `""` when the room did not say.
    let inviter: String
    let reason: String
    let state: State

    init(_ content: TackyMessageContent) {
        room = content.room
        inviter = content.inviter
        reason = content.reason
        state = State(rawValue: content.state) ?? .pending
    }
}

/// A stored group-call invite (`content.type == "call_invite"`).
struct TackyCallInvite: Equatable, Sendable {
    enum State: String, Sendable {
        case pending
        case joined
        case declined
        /// Any other word the backend has for an invite no longer answerable (`ended`, `left`, …).
        case other
    }

    /// The call's room: what `groupcall` methods take as `jid`.
    let room: String
    let inviter: String
    let video: Bool
    let state: State
    /// We are in that call now.
    let active: Bool
    /// Someone is in the call; `nil` while unknown.
    let live: Bool?
    /// A MUC2 voice channel's invite: `room` is the channel, joined as any call.
    let voice: Bool

    init(_ content: TackyMessageContent) {
        room = content.room
        inviter = content.inviter
        video = content.video
        state = State(rawValue: content.state) ?? .other
        active = content.active
        live = content.live
        voice = content.voice
    }

    /// Whether Join is still worth offering.
    var isJoinable: Bool {
        !active && state != .declined && live != false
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
    /// `voice`, `video_note`, or `""` as libtacky sends it; `sticker` when
    /// the row is one (`TackyMessage.attachments` marks it: libtacky says so
    /// on the message, `sticker` 1, never on the file).
    fileprivate(set) var kind: String
    let durationMilliseconds: Int64
    let hash: String
    let localPath: String
    let encrypted: Bool
    let downloaded: Bool
    /// libtacky 1.2.5: a XEP-0448 share whose encrypted source it cannot open
    /// (`cipher` or `source`); `url` is then empty. Drawn as a file that
    /// cannot be downloaded. `""` otherwise.
    let unreadable: String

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
        hash = value["hash"].stringValue
        localPath = value["localpath"].stringValue
        encrypted = value["encrypted"].boolValue
        downloaded = value["downloaded"].boolValue
        unreadable = value["unreadable"].stringValue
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
}

/// `message goto` / `goto_reply`.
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

/// `message search`. A remote search the archive refuses, or cannot run (no
/// full-text field), is an error reply, thrown by `messageSearch` (libtacky
/// 1.0.0-beta4; the page's `error` and `unsupported` flags are gone); source
/// `both` answers from the store instead.
struct SearchPage: Equatable, Sendable {
    let messages: [TackyMessage]
    let chatJIDs: [String]
    let last: Int64
    let lastChatJID: String
    let complete: Bool

    init(_ value: JSONValue) {
        let rows = value["messages"].arrayValue
        messages = rows.map(TackyMessage.init)
        chatJIDs = rows.map { $0["chat_jid"].stringValue }
        last = value["last"].int64Value
        lastChatJID = value["last_chat_jid"].stringValue
        complete = value["complete"].boolValue
    }
}

/// `message upload_slot`: a XEP-0363 slot and whether to encrypt into it.
struct UploadSlot: Equatable, Sendable {
    let putURL: String
    let getURL: String
    /// Name/value pairs the PUT must carry.
    let headers: [(name: String, value: String)]
    let maxFileSize: Int64
    let encrypt: Bool
    /// The type the PUT must state (libtacky 1.3.0-rc6): the slot was asked
    /// with it; "" from an older backend.
    let contentType: String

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
        contentType = value["content_type"].stringValue
    }

    static func == (lhs: UploadSlot, rhs: UploadSlot) -> Bool {
        lhs.putURL == rhs.putURL && lhs.getURL == rhs.getURL && lhs.maxFileSize == rhs.maxFileSize
            && lhs.encrypt == rhs.encrypt && lhs.contentType == rhs.contentType && lhs.headers.map(\.name) == rhs.headers.map(\.name)
            && lhs.headers.map(\.value) == rhs.headers.map(\.value)
    }
}
