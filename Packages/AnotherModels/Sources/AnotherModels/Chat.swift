@_exported import AnotherFormat
import Foundation

/// A conversation: an account's 1:1 chat or room, by the peer's or room's bare JID.
public struct ChatID: Hashable, Sendable {
    public var account: String
    public var jid: String

    /// Both as libtacky files them: the bare part lowercased, a resource as
    /// given. A chat is keyed by its exact spelling there, so `Bob@x` would
    /// be a second, empty chat beside the roster's `bob@x`.
    public init(account: String, jid: String) {
        (self.account, self.jid) = (Self.normalized(account), Self.normalized(jid))
    }

    static func normalized(_ jid: String) -> String {
        let jid = jid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = jid.firstIndex(of: "/") else { return jid.lowercased() }
        return jid[..<slash].lowercased() + jid[slash...]
    }
}

/// An avatar to load: whose, and which version (nil before one is known).
public struct AvatarRef: Hashable, Sendable {
    public var jid: String
    public var hash: String?

    public init(jid: String, hash: String? = nil) {
        (self.jid, self.hash) = (jid, hash)
    }
}

/// When a muted chat speaks again.
public enum Mute: Hashable, Sendable {
    case forever
    case until(Date)

    /// The wire's `muted` and `muted_until` ("", "never", or RFC 3339); a
    /// time already gone is not muted, whatever the flag.
    public init?(muted: Bool, until: String, now: Date = .now) {
        guard muted else { return nil }
        if until.isEmpty || until == "never" {
            self = .forever
        } else if let date = try? Date(until, strategy: .iso8601) {
            guard date > now else { return nil }
            self = .until(date)
        } else {
            self = .forever
        }
    }
}

/// A room's link to the server, as its row shows it.
public enum RoomState: String, Hashable, Sendable {
    case joined, joining, idle, disconnected, error
}

/// A row of the chat list.
public struct ChatSummary: Identifiable, Hashable, Sendable {
    public var id: ChatID
    public var title: String
    /// Beside a name nobody vouched for (a stranger's own): their address.
    public var address: String?
    /// The roster groups the contact is in, for tags.
    public var groups: [String] = []
    public var avatar: AvatarRef
    public var isRoom: Bool
    public var presence: Presence?
    public var roomState: RoomState?
    public var last: MessagePreview?
    public var date: Date?
    public var unread: Int
    public var unreadMentions: Int
    /// 0 when not pinned, else its 1-based place among the pinned.
    public var pinned: Int
    public var mute: Mute?
    public var draft: String?
    /// Who is typing now (nicks in a room; the peer's name in a 1:1).
    public var typing: [String]
    public var encrypted: Bool
    /// An invitation to the room, not joined yet.
    public var invited: Bool
    public var blocked: Bool
    /// The chat with one's own account ("Saved messages").
    public var isSelf: Bool
    /// A room's level; nil for a 1:1.
    public var notify: NotifyLevel?
    public var draftDate: Date?
    /// Our own last message's delivery; nil when the last is not ours.
    public var lastDelivery: Delivery?
    /// The last message's key (read markers, an invitation's answer).
    public var lastKey: Int64?

    public init(
        id: ChatID, title: String, avatar: AvatarRef? = nil, isRoom: Bool = false, presence: Presence? = nil,
        roomState: RoomState? = nil, last: MessagePreview? = nil, date: Date? = nil, unread: Int = 0,
        unreadMentions: Int = 0, pinned: Int = 0, mute: Mute? = nil, draft: String? = nil, typing: [String] = [],
        encrypted: Bool = false, invited: Bool = false, blocked: Bool = false, isSelf: Bool = false,
        notify: NotifyLevel? = nil, draftDate: Date? = nil, lastDelivery: Delivery? = nil, lastKey: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.avatar = avatar ?? AvatarRef(jid: id.jid)
        self.isRoom = isRoom
        self.presence = presence
        self.roomState = roomState
        self.last = last
        self.date = date
        self.unread = unread
        self.unreadMentions = unreadMentions
        self.pinned = pinned
        self.mute = mute
        self.draft = draft
        self.typing = typing
        self.encrypted = encrypted
        self.invited = invited
        self.blocked = blocked
        self.isSelf = isSelf
        self.notify = notify
        self.draftDate = draftDate
        self.lastDelivery = lastDelivery
        self.lastKey = lastKey
    }
}
