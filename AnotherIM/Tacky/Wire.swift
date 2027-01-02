import Foundation
import Synchronization

// The rows the backend sends, read off `JSONValue`s. The field names are the
// wire's, transcribed from tackywire's typed table (`-types`, `-schemas`)
// and anotherim-web's `protocol/model.ts`; a field not in that table arrives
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
    return dateFromRFC3339(text)
}

/// An RFC 3339 stamp, with or without fractional seconds, as `Date`.
func dateFromRFC3339(_ text: String) -> Date? {
    RFC3339.plain.date(from: text) ?? RFC3339.fractional.date(from: text)
}

/// Made once: a formatter costs more to make than a stamp to read, and a
/// catch-up reads one per row. `ISO8601DateFormatter` is safe to share
/// across threads, though not marked `Sendable`.
private enum RFC3339 {
    nonisolated(unsafe) static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    nonisolated(unsafe) static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

// MARK: - Accounts and connection

/// `conn State` as connection.tcl reports it: the schema's `ConnState`
/// (Generated/TackyWire.swift), whose `init(wire:)` reads a word it does not
/// know as `.disconnected`. `.offline` is the host having said there is no
/// network (`conn set_online 0`, LIVENESS.md §9): held like `suspended`, but
/// the session dials by itself when told the network is back.
typealias TackyConnState = TackyTypes.ConnState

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

/// `account link_device {acc}`: the sign-in code another device scans.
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

/// `storage status {}`, a bare string: the schema's open `StorageStatus`
/// (Generated/TackyWire.swift), a word it does not list kept as `.other`.
typealias StorageStatus = TackyTypes.StorageStatus

extension StorageStatus {
    /// Whether the store is open for use: every account's history, roster
    /// and keys can be read, every module is there. Not in `call`.
    var isOpen: Bool {
        switch self {
        case .plaintext, .unlocked: return true
        default: return false
        }
    }

    /// Whether accounts.db is open: `isOpen`, or the call tier alone
    /// (`call`, libtacky 1.0.4), where the accounts are signed in for calls
    /// only and the settings, `conn` and `calls` modules answer; the
    /// per-account stores and their modules (push, message, roster) do not.
    var isReadable: Bool {
        isOpen || self == .call
    }
}

/// `storage info {}`: what the lock screen may offer.
struct StorageLockInfo: Equatable, Sendable {
    /// `passphrase`, `pin`, `device`.
    let slots: [String]
    /// The slots that also need the device's 32 bytes.
    let hardware: [String]
    /// The app's own delay, which libtacky only stores (alpha8): the app
    /// runs the timer and calls `storage lock` (AppEnvironment.autolockIfAway).
    let autolockSeconds: Int
    /// Whether the answer named the delay at all: one that does not leaves it unknown, not off.
    let saysAutolock: Bool
    /// Why the store is locked (`lockedBy`): `startup`, `manual`, or empty.
    let reason: String
    /// Whether the store is split in two tiers (libtacky 1.0.4): accounts.db
    /// under the call keyring (`slots`, K1), every per-account store under
    /// the main keyring (`mainSlots`, K2). False from a backend that does not
    /// say, which is an unsplit store.
    let split: Bool
    /// `none` (plaintext or locked), `call` (accounts.db only) or `main`
    /// (everything open); empty from an older backend.
    let tier: String
    /// The main keyring's slots; the same as `slots` on an unsplit store.
    let mainSlots: [String]
    /// The main slots that also need the device's 32 bytes (K2).
    let mainHardware: [String]
    /// This start found accounts.db plaintext beside its keyrings, which libtacky moved aside
    /// (libtacky 1.3.5, `storage <FoundPlaintext>`)
    let foundPlaintext: Bool

    init(_ value: JSONValue) {
        slots = value["slots"].stringArray
        hardware = value["hardware"].stringArray
        autolockSeconds = value["autolock"].intValue
        saysAutolock = !value["autolock"].isNull
        reason = value["lockedBy"].stringValue
        split = value["split"].boolValue
        tier = value["tier"].stringValue
        mainSlots = value["mainSlots"].isNull ? value["slots"].stringArray : value["mainSlots"].stringArray
        mainHardware = value["mainHardware"].isNull ? value["hardware"].stringArray : value["mainHardware"].stringArray
        foundPlaintext = value["foundPlaintext"].boolValue
    }

    var hasPin: Bool { slots.contains("pin") }
    var hasDeviceSlot: Bool { slots.contains("device") }
    var hasPassphrase: Bool { slots.contains("passphrase") }
    /// Whether a device-slot unlock opens everything: the call tier's
    /// `device` slot, and on a split store the main tier's too.
    var deviceSlotOpensEverything: Bool { hasDeviceSlot && (!split || mainSlots.contains("device")) }
}

// MARK: - The chat list

/// `chat_entry`: one row of `chatlist get` and of every `chatlist Item`.
struct ChatEntry: Equatable, Sendable, Identifiable {
    let jid: String
    let name: String
    let groupchat: Bool
    /// `chat`, `muc`, `secret`; a backend from before channels sends none.
    let kind: String
    let autojoin: Bool
    let lastActivity: Int64
    let unread: Int
    let unreadMentions: Int
    /// How many of `unread` are read messages a correction made unread again (libtacky 1.4); each is in
    /// `unreadMentions` too.
    let unreadAgain: Int
    /// Marked unread by the person (`chatlist mark_unread`, libtacky 1.2.5),
    /// synced to the account's other devices; `unread` keeps the real count.
    let markedUnread: Bool
    /// `roster`, `bookmarks`, `free`.
    let source: String
    /// where `name` came from: `roster` (the user's own words), `pep` (the nick they publish),
    /// `carried` (the nick their own message or request carried); "" for a room or none
    let nameSource: String
    let subscription: String
    let ask: String
    let roomState: String
    let roomReason: String
    /// The stanza error condition the last join failed with
    /// (`registration-required`, `conflict`, `gone`, …), "" unless
    /// `roomState` is `error`: what the gate words the refusal from, as
    /// anotherim-js's `joinFailure` does, `roomReason` being libtacky's
    /// English for it.
    let roomError: String
    let lastMessage: TackyMessage?
    /// NOTIFY.md §2: with the expiry applied by the backend; re-checked by
    /// `isMuted(at:)` so a bell never outlives its span.
    let muted: Bool
    /// `""`, `never`, or an RFC 3339 stamp.
    let mutedUntil: String
    /// When a mute ends; nil when it has none or none can be read.
    let muteEnd: Date?
    /// NOTIFY.md §3: the draft other devices published, and its stamp.
    let draft: String
    let draftStamp: String
    let selfChat: Bool
    let pinned: Int
    let callable: Bool
    let blocked: Bool
    /// A room we are not in that holds an invite still `pending`.
    let invited: Bool
    /// The user closed the chat (`chatlist close`); it comes back with a new message.
    let closed: Bool
    /// The policy as one word (chatlist.tcl): `all` (not muted), `mentions`
    /// (muted, a mention still alerts: a room's default) or `none`.
    let notify: String
    /// Every message with no sound unless it mentions us (libtacky 1.3 `quiet`); never with `muted`.
    let quiet: Bool
    /// A MUC2 channel's room (libtacky 1.3, `mux_room`): the room its
    /// channels group under in the list, the lobby's being its own JID; ""
    /// for every other row.
    let muc2Room: String
    /// Beside `muc2Room`: `text`, `voice` or `feed`.
    let muc2Kind: String
    /// Any MUX row's: how its messages go (`mux_encryption`): `none`, `omemo`, `megolm`, `unknown`, `unsupported`.
    let muxEncryption: String
    /// What a client needs to use the channel (`requires`, feature vars).
    let requires: [String]
    /// A lobby in the clear where we encrypted before: `ask`, we go on and the user may be asked once; `required`, what
    /// is written waits for their word; "" when there is nothing to ask (`mux_lobby_choice`).
    let muxLobbyChoice: String
    let raw: JSONValue
    /// Which reading of the wire this is: a copy of the same one has the
    /// same, and every field is a `let`, so equal revisions are equal rows
    /// without a field compared (`==`, as `TackyMessage`'s).
    private let revision: UInt64

    var id: String { jid }

    private static let revisions = Atomic<UInt64>(0)

    init(_ value: JSONValue) {
        revision = Self.revisions.add(1, ordering: .relaxed).newValue
        jid = value["jid"].stringValue
        name = value["name"].stringValue.withoutInvisibleControls
        groupchat = value["groupchat"].boolValue
        let wireKind = value["kind"].stringValue
        kind = wireKind.isEmpty ? (value["groupchat"].boolValue ? "muc" : "chat") : wireKind
        autojoin = value["autojoin"].boolValue
        lastActivity = value["last_activity"].int64Value
        unread = value["unread"].intValue
        unreadMentions = value["unread_mentions"].intValue
        unreadAgain = value["unread_again"].intValue
        markedUnread = value["marked_unread"].boolValue
        source = value["source"].stringValue
        nameSource = value["name_source"].stringValue
        subscription = value["subscription"].stringValue
        ask = value["ask"].stringValue
        roomState = value["room_state"].stringValue
        roomReason = value["room_reason"].stringValue
        roomError = value["room_error"].stringValue
        lastMessage = value["last_message"].object == nil ? nil : TackyMessage(value["last_message"])
        muted = value["muted"].boolValue
        mutedUntil = value["muted_until"].stringValue
        muteEnd = mutedUntil.isEmpty || mutedUntil == "never" ? nil : dateFromWireStamp(.string(mutedUntil))
        draft = value["draft"].stringValue
        draftStamp = value["draft_ts"].stringValue
        selfChat = value["self"].boolValue
        pinned = value["pinned"].intValue
        callable = value["callable"].boolValue
        blocked = value["blocked"].boolValue
        invited = value["invited"].boolValue
        closed = value["closed"].boolValue
        notify = value["notify"].stringValue
        quiet = value["quiet"].boolValue
        muc2Room = value["mux_room"].stringValue
        muc2Kind = value["mux_kind"].stringValue
        muxEncryption = value["mux_encryption"].stringValue
        requires = value["requires"].arrayValue.map(\.stringValue)
        muxLobbyChoice = value["mux_lobby_choice"].stringValue
        raw = value
    }

    /// Every field is read from `raw`, so two rows with equal `raw` are
    /// equal. The chat list compares its rows after every burst: the rows
    /// it still holds as they were read are equal at once, a changed one
    /// mostly differs in its stamp or count, and only a row read again
    /// unchanged walks its whole `raw`.
    static func == (lhs: ChatEntry, rhs: ChatEntry) -> Bool {
        if lhs.revision == rhs.revision { return true }
        return lhs.jid == rhs.jid && lhs.lastActivity == rhs.lastActivity && lhs.unread == rhs.unread
            && lhs.name == rhs.name && lhs.raw == rhs.raw
    }

    /// Their request to be a contact is the last thing in the chat, answered or not: while it waits, the
    /// row's line says so in the accent (`Push.contactRequest`'s words) in place of a preview.
    var lastIsContactRequest: Bool {
        lastMessage?.content?.type == .subscriptionRequest
    }

    /// What is left of an address at its narrowest (anotherim-js views/address-tag.ts
    /// `splitAddress`): its domain from the `@`, else its last ten characters, so the domain is
    /// always read.
    static func addressTail(of address: String) -> String {
        guard address.count > 14 else { return address }
        if let at = address.lastIndex(of: "@"), at != address.startIndex,
           address.distance(from: at, to: address.endIndex) <= 18 {
            return String(address[at...])
        }
        return String(address.suffix(10))
    }

    /// The address that stands beside a name nobody vouched for (anotherim-js
    /// state/stranger-name.ts): one the person chose and sent or published
    /// themselves while not in the roster, so "Mom" from a stranger cannot pass
    /// for the roster's Mom. nil where the name stands alone: the user's own
    /// name for them, a contact's published nick, a room, no name at all.
    var strangerAddress: String? {
        guard !isRoom, !jid.contains("/"), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let unvouched = nameSource == "carried" || (nameSource == "pep" && source != "roster")
        return unvouched ? bareJID : nil
    }

    /// A XEP-0045 room's row (its `jid` ends in `?join`).
    var isRoom: Bool {
        kind == "muc" || groupchat
    }

    /// a room's private message, `room@service/nick` (anotherim-js `isPm`): the row's flag, else a
    /// resource on a jid that is no room's, but not a secret chat's, whose jid has one too
    var isPrivateInRoom: Bool {
        if kind == "secret" || kind == "mtproto" { return false }
        return raw["pm"].boolValue || (!groupchat && jid.contains("/") && !jid.hasSuffix("?join"))
    }

    /// an OTR secret chat's row, its `jid` the full JID of the one device it is with
    var isSecret: Bool {
        kind == "secret"
    }

    /// they ask for the secret chat, and wait for accept or decline
    var isAskingSecret: Bool {
        isSecret && raw["otr_state"].stringValue == "pending"
    }

    /// a secret chat with a conversation to end: encrypted, or being set up
    var isLiveSecret: Bool {
        isSecret && ["encrypted", "awaiting"].contains(raw["otr_state"].stringValue)
    }

    /// a chat that stands beside its peer's ordinary one under an address with a resource
    var isPrivateChat: Bool {
        isPrivateInRoom || isSecret
    }

    /// whom a secret chat is with, bare; nil on any other row
    var secretPeer: BareJID? {
        guard isSecret else { return nil }
        let peer = raw["peer"].stringValue
        return try? BareJID(peer.isEmpty ? JIDText.bare(jid) : peer)
    }

    /// the occupant id the last message came with; "" when it is ours or came without one
    var lastOccupantID: String {
        lastMessage.map { $0.isOutgoing ? "" : $0.occupantID } ?? ""
    }

    /// a private message's room, bare; nil on any other row
    var privateRoom: BareJID? {
        guard isPrivateInRoom else { return nil }
        let room = raw["room"].stringValue
        return try? BareJID(chat: room.isEmpty ? JIDText.bare(jid) : room)
    }

    /// the occupant's nick in a private message: the row's, else the address's resource (js `pmNick`)
    var privateNick: String {
        let nick = raw["nick"].stringValue
        return nick.isEmpty ? RoomAddress.nick(ofOccupant: jid) ?? "" : nick
    }

    /// a private message with `nick` in `room` before it has a row (js `pmEntry`)
    static func privateMessage(room: BareJID, nick: String, roomName: String) -> ChatEntry {
        ChatEntry(.object([
            "jid": .string(RoomAddress.occupant(room: room.rawValue, nick: nick)),
            "name": .string(nick),
            "kind": "chat",
            "pm": true,
            "room": .string(RoomAddress.chat(room.rawValue)),
            "nick": .string(nick),
            "room_name": .string(roomName),
            "approved": true,
            "source": "free"
        ]))
    }

    /// a secret chat just asked for, before its row has come
    static func secret(jid: String, name: String) -> ChatEntry {
        ChatEntry(["jid": .string(jid), "peer": .string(JIDText.bare(jid)), "name": .string(name), "kind": "secret", "otr_state": "awaiting"])
    }

    /// the row of a private message known by its address alone, `room@service/nick`; nil for any other address
    static func privateMessage(jid: String) -> ChatEntry? {
        guard !jid.hasSuffix("?join"), let nick = RoomAddress.nick(ofOccupant: jid),
              let room = try? BareJID(JIDText.bare(jid)), room.localpart != nil
        else { return nil }
        return privateMessage(room: room, nick: nick, roomName: "")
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
        return muteEnd.map { $0 > now } ?? true
    }

    /// A room muted with its mentions let through (`notify` `mentions`:
    /// Mentions only), so the push of a mention there rings.
    var letsMentionsThrough: Bool {
        isRoom && notify == "mentions"
    }

    /// Quiet, and not muted (a mute wins).
    func isQuiet(at now: Date = Date()) -> Bool {
        quiet && !isMuted(at: now)
    }

    static func muteExpired(_ until: String, at now: Date) -> Bool {
        guard !until.isEmpty, until != "never" else { return false }
        guard let date = dateFromWireStamp(.string(until)) else { return false }
        return date <= now
    }

    var draftDate: Date? {
        dateFromWireStamp(.string(draftStamp))
    }

    /// The row with a draft: since libtacky 1.3 the row carries none, and
    /// the host's sync store does (`TackyAPI.withStoredDraft`).
    func withDraft(_ text: String, stamp: String) -> ChatEntry {
        guard text != draft || stamp != draftStamp else { return self }
        var fields = raw.objectValue
        fields["draft"] = .string(text)
        fields["draft_ts"] = .string(stamp)
        return ChatEntry(.object(fields))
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
    /// arrived live, `key_changed` on one refused for its sender's new key,
    /// a warning told as a message is; `""` on every other row.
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
    /// hidden links and spoilers over the words (https://ns.another.im/spans/0), offsets in code points into `body`
    let spans: [TackyTypes.Span]
    /// Whether the row names us, as libtacky decided when it arrived: the
    /// rules notifications and `unread_mentions` follow (noping, a role
    /// mention only from a moderator, our nick in the text).
    let mentionsMe: Bool
    /// Read already, and unread again since a correction came late or changed much of it (libtacky 1.4
    /// `unread_again`); `message mark_own_read` naming the row reads it.
    let unreadAgain: Bool
    /// A XEP-0382 spoiler (libtacky 1.3.10): the whole message, words and files, stays hidden until the reader
    /// asks for it; `spoilerHint` is what the sender said about it, "" for nothing.
    let spoiler: Bool
    let spoilerHint: String
    /// The link previews the sender attached (XEP-0511), as the cards under
    /// the words draw them (`LinkPreviewRules.shown`); none on a tombstone.
    let linkPreviews: [TackyLinkPreview]
    let styled: JSONValue
    /// The disappearing-messages timer (XEP-0466) it came or went under, in seconds; 0 for none.
    let ttl: Int
    /// When its time ends, in microseconds; 0 while the count has not started.
    let expiresAt: Int64
    /// XEP-0439: the buttons it offers and the replies it suggests, in the order sent (`ChatQuickResponses` says which are drawn)
    let actions: [TackyTypes.QuickAction]
    let responses: [TackyTypes.QuickResponse]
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
        spans = value["spans"].arrayValue.map(TackyTypes.Span.init(fromWire:))
        mentionsMe = value["mentions_me"].boolValue
        unreadAgain = !value["unread_again"].stringValue.isEmpty
        spoiler = value["spoiler"].boolValue && !retracted
        spoilerHint = value["spoiler_hint"].stringValue
        linkPreviews = retracted || value["link_metadata"].isNull ? [] : LinkPreviewRules.shown(
            body: content.map { $0.type == .media ? $0.caption : $0.body } ?? "", list: value["link_metadata"]
        )
        styled = value["styled"]
        ttl = value["ttl"].intValue
        expiresAt = value["expires_at"].int64Value
        actions = value["actions"].arrayValue.map(TackyTypes.QuickAction.init(fromWire:))
        responses = value["responses"].arrayValue.map(TackyTypes.QuickResponse.init(fromWire:))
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

    /// libtacky's own words for it (omemo.tcl `DECRYPT_FAILED`)
    static let keyChangedBody = "[OMEMO] Sender's identity key changed - possible MITM"

    static var keyChangedWords: String {
        String(
            localized: "Chat.unreadable.keyChanged",
            defaultValue: "Message not opened: the sender’s key changed. A reinstalled app looks like this, and so does someone else posing as them"
        )
    }

    /// over the size libtacky reads (its setting `message_max_kib`): only who sent it and when is kept
    var isTooLarge: Bool {
        encryption == "unreadable:too-large"
    }

    /// libtacky's own words in the place of such a message (msglimit.tcl): all a notification has to tell it by
    static let tooLargeBody = "[A message here was too large to be read.]"

    static var tooLargeWords: String {
        String(localized: "Chat.message.tooLarge", defaultValue: "Message too large to show")
    }

    /// kept until it can be opened, then read in place (`message Edited`): its sender's key is still to come, or the
    /// catch-up read it ahead of its turn and gave it no words at all
    var isSealed: Bool {
        unreadable == "sealed"
    }

    var isWaitingForKey: Bool {
        isSealed && content?.body == Self.waitingForKeyBody
    }

    /// libtacky's own words in the place of such a message (omemo.tcl `KEY_WAIT_TEXT`)
    static let waitingForKeyBody = "[OMEMO] Waiting for the key of the sender's device"

    static var waitingForKeyWords: String {
        String(localized: "Chat.message.waitingForKey", defaultValue: "Waiting for the key to this message")
    }

    /// libtacky's own words in the place of an OMEMO message that did not open (omemo.tcl `DECRYPT_FAILED`): for half of
    /// them the row has nothing else to tell it by
    enum Unopened: String, CaseIterable {
        case notForUs = "[OMEMO] Message not encrypted for this device"
        case failed = "[OMEMO] Could not decrypt message"
        case malformed = "[OMEMO] Could not read message payload"
        case unlisted = "[OMEMO] Message from a device the sender does not list"
        case unknownSender = "[OMEMO] Could not decrypt message: the room did not say who sent it"
        case noKey = "[OMEMO] Could not decrypt message: no key for this device yet"
        case mismatch = "[OMEMO] Message refused: written for another conversation"

        /// to the one it was sent to
        var words: String {
            switch self {
            case .notForUs, .unknownSender:
                TackyMessage.unreadableWords

            case .failed, .malformed:
                String(localized: "Chat.unopened.failed", defaultValue: "Message could not be opened. Ask them to send it again")

            case .unlisted:
                String(
                    localized: "Chat.unopened.unlisted",
                    defaultValue: "Message not opened: it came from a device not on the sender’s list. Ask them if they sent it"
                )

            case .noKey:
                String(localized: "Chat.unopened.noKey", defaultValue: "Message not opened: its key didn’t come. Ask them to send it again")

            case .mismatch:
                String(
                    localized: "Chat.unopened.mismatch",
                    defaultValue: "Message not opened: it doesn’t match this chat, its sender or the time. Ask them if they sent it"
                )
            }
        }
    }

    /// what a row says in the place of such a message; one written on another device of ours has nobody to ask
    var unopenedWords: String? {
        guard encryption == "omemo", let body = content?.body, body.hasPrefix("[OMEMO] "), let unopened = Unopened(rawValue: body) else { return nil }
        return isOutgoing || !unreadable.isEmpty ? Self.unreadableWords : unopened.words
    }

    static var unreadableWords: String {
        String(localized: "Notice.unreadable", defaultValue: "Encrypted message this device can't read")
    }

    /// a notification has only the words to tell such a message by
    static func noticeWords(_ body: String) -> String? {
        body == tooLargeBody ? tooLargeWords : Unopened(rawValue: body)?.words
    }

    /// what it said is not here: nothing to pass on or correct
    var isStandIn: Bool {
        isTooLarge || isWaitingForKey || unopenedWords != nil
    }

    /// a reply's quote is the quoted row's text as stored, libtacky's words for one that is not here
    var quotedWords: String {
        switch replyBody {
        case Self.tooLargeBody: Self.tooLargeWords
        case Self.waitingForKeyBody: Self.waitingForKeyWords
        case Self.keyChangedBody: Self.keyChangedWords
        default: Unopened(rawValue: replyBody) == nil ? replyBody : Self.unreadableWords
        }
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
            // a timer's change and a pin's line may be told on our own side's row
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
        if unreadable == "key_changed" { return Self.keyChangedWords }
        if isTooLarge { return Self.tooLargeWords }
        if isWaitingForKey { return Self.waitingForKeyWords }
        if let unopenedWords { return unopenedWords }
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
    var isCaptioned: Bool {
        content?.type == .media && !attachments.isEmpty && !attachments.contains(where: \.isSticker)
    }

    /// the key of an encrypted file is in its address: libtacky never sends that in the clear (message.tcl `RowCarriesAesgcm`)
    var carriesFileKey: Bool {
        (attachments.map(\.url) + [body]).contains { text in
            ["aesgcm://", "aescbc://"].contains { text.range(of: $0, options: .caseInsensitive) != nil }
        }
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

    /// our words over the size our server takes (XEP-0478), which no Retry changes: libtacky wrote nothing of them
    var isTooLongToSend: Bool {
        isOutgoing && isFailed && !retracted && failReason == "too-large" && content?.type == .text && attachments.isEmpty && !body.isEmpty
    }

    static var tooLongWords: String {
        String(localized: "Chat.message.failed.tooLarge", defaultValue: "Too long for your server")
    }

    /// our server refused it: we block them (XEP-0191 3.5)
    var isRefusedByBlock: Bool {
        isFailed && failReason == "blocked"
    }

    /// a group's OMEMO refused it since the group is open or anonymous: no reason of its own, told by the error's words
    /// (omemo.tcl `PlanRoom`). it stays marked as encrypted, so Retry fails until the group can be encrypted again
    var isRefusedByOpenRoom: Bool {
        isFailed && failReason == "encrypt"
            && (isRefusedInClear || ["can no longer be encrypted", "cannot use OMEMO"].contains(where: error.contains))
    }

    /// "Send without encryption…" on an encrypted file: libtacky never sends its link in the clear (message.tcl `resend`)
    var isRefusedInClear: Bool {
        ["an encrypted file is not sent", "an encrypted album is not sent"].contains(where: error.contains)
    }

    var isEncrypted: Bool {
        encryption == "omemo" || encryption == "otr"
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
            && lhs.unreadAgain == rhs.unreadAgain && lhs.spoiler == rhs.spoiler && lhs.spoilerHint == rhs.spoilerHint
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
            && lhs.linkPreviews == rhs.linkPreviews && lhs.actions == rhs.actions && lhs.responses == rhs.responses
    }
}

struct TackyReaction: Equatable, Sendable {
    let reactors: [String]
    let mine: Bool
    /// those of `reactors` whose reaction came in the clear on an encrypted message: a server can have written it
    /// (libtacky 1.5.0-rc2)
    let unsealed: [String]

    static func parse(_ value: JSONValue) -> [String: TackyReaction] {
        var out: [String: TackyReaction] = [:]
        for (emoji, entry) in value.objectValue {
            out[emoji] = TackyReaction(reactors: entry["reactors"].stringArray, mine: entry["mine"].boolValue, unsealed: entry["unsealed"].stringArray)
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
        let local = jid.split(separator: "@", maxSplits: 1).first.map(String.init) ?? ""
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
    /// A voice channel's invite (a room with channels, libtacky 1.3): `room` is the channel.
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
            && lhs.active == rhs.active && lhs.live == rhs.live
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
    /// A voice channel's invite: `room` is the channel, joined as any call.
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
    /// The name, size and type came beside the ciphertext, where a server on the way can write them: `outside` (OMEMO
    /// 0.3, libtacky 1.5.0-rc2) or `name_unauthenticated` (a direct file under JET, 1.1.0).
    let nameUnconfirmed: Bool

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
        nameUnconfirmed = value["outside"].boolValue || value["name_unauthenticated"].boolValue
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
    /// The type the PUT must state (libtacky 1.3.0-rc6); "" from an older backend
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
        name = value["name"].stringValue.withoutInvisibleControls
        subscription = value["subscription"].stringValue
        ask = value["ask"].stringValue
        approved = value["approved"].boolValue
        groups = value["groups"].stringArray
    }
}

/// `presence`, one resource's or the best one's.
struct TackyPresence: Equatable, Sendable {
    /// `available`, `chat`, `away`, `xa`, `dnd`; `offline` in `presence get`'s
    /// offline shape (presencemod.tcl `Offline`).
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

    /// the client behind the resource; nil when its caps said nothing
    var client: DeviceClient? {
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let client = DeviceClient(
            name: trimmed(clientName), software: trimmed(raw["client"]["software"].stringValue), system: trimmed(raw["client"]["os"].stringValue)
        )
        return client == DeviceClient() ? nil : client
    }

    /// Online only on a show an available resource has: libtacky stores a
    /// bare `<presence/>` as `available`, so no show, an empty one or
    /// anything else (the offline shape, a backend without the module) is
    /// offline and never draws a contact online.
    var isOnline: Bool {
        Self.onlineShows.contains(show)
    }

    static let onlineShows: Set<String> = ["available", "chat", "away", "xa", "dnd"]
}

/// `vcard fetch` (a VcardCard) / `vcard get` (a VcardGetReply, with `fetched`):
/// the four name fields, the only ones a screen shows yet.
struct VCardInfo: Equatable, Sendable {
    let fullName: String
    let given: String
    let family: String
    let nickname: String
    let fetched: Bool

    init(_ value: JSONValue) {
        fullName = value["fn"].stringValue.withoutInvisibleControls
        given = value["given"].stringValue.withoutInvisibleControls
        family = value["family"].stringValue.withoutInvisibleControls
        nickname = value["nickname"].stringValue.withoutInvisibleControls
        fetched = value["fetched"].bool ?? true
    }

    /// `vcard fetch`'s VcardCard: a contact's card, fetched by definition.
    init(card: TackyTypes.VcardCard) {
        fullName = (card.fn ?? "").withoutInvisibleControls
        given = (card.given ?? "").withoutInvisibleControls
        family = (card.family ?? "").withoutInvisibleControls
        nickname = (card.nickname ?? "").withoutInvisibleControls
        fetched = true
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
    /// `untrusted` when the user refused the device before its key was in;
    /// it becomes `trust` when the key comes (`trust` reads `undecided`
    /// meanwhile). Empty otherwise.
    let pending: String
    let label: String
    /// The resource the device last wrote from; `""` when none was seen. Display only.
    let resource: String
    /// The member the device belongs to, in a room's list (`trust_list` with the room's JID).
    let jid: String
    /// A `trusted` key the user checked, rather than one trusted blindly.
    let verified: Bool
    /// The OMEMO versions the device speaks: `v2`, `legacy`.
    let profiles: [String]
    /// When the device was last heard from, seconds; 0 when never.
    let lastActive: Int64

    var id: Int { device }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue.lowercased()
        device = value["device"].intValue
        active = value["active"].boolValue
        fingerprint = value["fingerprint"].stringValue
        newFingerprint = value["new_fingerprint"].stringValue
        trust = value["trust"].stringValue
        pending = value["pending"].stringValue
        label = value["label"].stringValue
        resource = value["resource"].stringValue
        verified = value["verified"].boolValue
        profiles = value["profiles"].stringArray
        lastActive = value["last_active"].int64Value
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
    let identities: [Identity]

    /// One `category/type/name` identity from the service's disco#info.
    struct Identity: Equatable, Sendable {
        let category: String
        let type: String
        let name: String
    }

    var id: String { jid }

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue
        name = value["name"].stringValue
        category = value["category"].stringValue
        type = value["type"].stringValue
        features = value["features"].stringArray
        identities = value["identities"].arrayValue.map {
            Identity(category: $0["category"].stringValue, type: $0["type"].stringValue, name: $0["name"].stringValue)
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

/// `caps server_identities` rows.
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

/// `caps software_version {acc, to}`: the schema's CapsSoftwareVersionReply,
/// `{name, os, version}`. A refusal or a timeout is an error reply, which
/// `TackyAPI.capsSoftwareVersion` throws; there is no `error` field any more.
struct SoftwareVersion: Equatable, Sendable {
    let name: String
    let version: String
    let os: String

    init(_ value: JSONValue) {
        name = value["name"].stringValue
        version = value["version"].stringValue
        os = value["os"].stringValue
    }
// swiftlint:disable:next file_length
}
