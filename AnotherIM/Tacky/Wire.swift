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

    init(_ value: JSONValue) {
        slots = value["slots"].stringArray
        hardware = value["hardware"].stringArray
        autolockSeconds = value["autolock"].intValue
        reason = value["lockedBy"].stringValue
        split = value["split"].boolValue
        tier = value["tier"].stringValue
        mainSlots = value["mainSlots"].isNull ? value["slots"].stringArray : value["mainSlots"].stringArray
        mainHardware = value["mainHardware"].isNull ? value["hardware"].stringArray : value["mainHardware"].stringArray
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
    /// What a client needs to use the channel (`requires`, feature vars).
    let requires: [String]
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
        name = value["name"].stringValue
        groupchat = value["groupchat"].boolValue
        let wireKind = value["kind"].stringValue
        kind = wireKind.isEmpty ? (value["groupchat"].boolValue ? "muc" : "chat") : wireKind
        autojoin = value["autojoin"].boolValue
        lastActivity = value["last_activity"].int64Value
        unread = value["unread"].intValue
        unreadMentions = value["unread_mentions"].intValue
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
        requires = value["requires"].arrayValue.map(\.stringValue)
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

    /// The bare JID without a room's `?join` suffix.
    var bareJID: String {
        ChatEntry.stripJoin(jid)
    }

    static func stripJoin(_ jid: String) -> String {
        jid.hasSuffix("?join") ? String(jid.dropLast(5)) : jid
    }

    /// A MUC2 channel, the lobby included (anotherim-js `isMuc2`).
    var isMuc2: Bool {
        !muc2Room.isEmpty
    }

    /// The room's lobby: the channel whose JID is the room's (`isLobby`).
    var isMuc2Lobby: Bool {
        isMuc2 && bareJID.lowercased() == ChatEntry.stripJoin(muc2Room).lowercased()
    }

    /// The row's mute with its expiry applied on the client too: an instant
    /// already gone is not muted, whatever the flag (NOTIFY.md §7, Qt).
    func isMuted(at now: Date = Date()) -> Bool {
        guard muted else { return false }
        return !ChatEntry.muteExpired(mutedUntil, at: now)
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

    /// When a mute ends; nil when it has none or none can be read.
    var muteEnd: Date? {
        guard !mutedUntil.isEmpty, mutedUntil != "never" else { return nil }
        return dateFromWireStamp(.string(mutedUntil))
    }

    static func muteExpired(_ until: String, at now: Date) -> Bool {
        guard !until.isEmpty, until != "never" else { return false }
        guard let date = dateFromWireStamp(.string(until)) else { return false }
        return date <= now
    }

    var lastActivityDate: Date? {
        lastActivity > 0 ? dateFromMicroseconds(lastActivity) : nil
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
        fullName = value["fn"].stringValue
        given = value["given"].stringValue
        family = value["family"].stringValue
        nickname = value["nickname"].stringValue
        fetched = value["fetched"].bool ?? true
    }

    /// `vcard fetch`'s VcardCard: a contact's card, fetched by definition.
    init(card: TackyTypes.VcardCard) {
        fullName = card.fn ?? ""
        given = card.given ?? ""
        family = card.family ?? ""
        nickname = card.nickname ?? ""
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
}
