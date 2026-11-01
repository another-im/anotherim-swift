import AnotherFormat
import Foundation

/// Someone in the roster.
public struct Contact: Identifiable, Hashable, Sendable {
    public enum Subscription: Hashable, Sendable {
        /// Both see each other.
        case mutual
        /// We see them; they asked or not.
        case theyShare
        /// They see us.
        case weShare
        case none
    }

    public var id: String { jid }
    public var jid: String
    public var name: String
    public var subscription: Subscription
    /// Our request to see them waits.
    public var requested: Bool
    public var presence: Presence
    public var status: String?
    public var lastSeen: Date?
    public var blocked: Bool

    public init(
        jid: String, name: String, subscription: Subscription = .mutual, requested: Bool = false,
        presence: Presence = .offline, status: String? = nil, lastSeen: Date? = nil, blocked: Bool = false
    ) {
        (self.jid, self.name, self.subscription, self.requested, self.presence, self.status, self.lastSeen, self.blocked) =
            (jid, name, subscription, requested, presence, status, lastSeen, blocked)
    }

    /// The wire's `subscription` (none/to/from/both).
    public static func subscription(_ wire: String) -> Subscription {
        switch wire {
        case "both": .mutual
        case "to": .theyShare
        case "from": .weShare
        default: .none
        }
    }
}

/// Someone in a room.
public struct Occupant: Identifiable, Hashable, Sendable {
    /// What a member list says about them: one word from role and affiliation.
    public enum Rank: Int, Comparable, Hashable, Sendable {
        case owner, admin, moderator, member, reader, none

        /// Affiliation owner/admin wins; then the role; an outcast is nobody.
        public init(role: String, affiliation: String) {
            switch (affiliation, role) {
            case ("outcast", _): self = .none
            case ("owner", _): self = .owner
            case ("admin", _): self = .admin
            case (_, "moderator"): self = .moderator
            case (_, "visitor"): self = .reader
            case (_, "participant"), ("member", _): self = .member
            default: self = .none
            }
        }

        public static func < (lhs: Rank, rhs: Rank) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The badge a list shows; nothing for the ordinary.
        public var badge: String? {
            switch self {
            case .owner: "Owner"
            case .admin: "Admin"
            case .moderator: "Moderator"
            case .reader: "Reader"
            case .member, .none: nil
            }
        }
    }

    public var id: String { nick }
    public var nick: String
    /// When the room shows it.
    public var jid: String?
    public var rank: Rank
    public var presence: Presence
    public var isMe: Bool

    public init(nick: String, jid: String? = nil, rank: Rank = .member, presence: Presence = .online, isMe: Bool = false) {
        (self.nick, self.jid, self.rank, self.presence, self.isMe) = (nick, jid, rank, presence, isMe)
    }
}

/// One of the user's accounts.
public struct Account: Identifiable, Hashable, Sendable {
    public enum Connection: Hashable, Sendable {
        case disabled, offline, connecting, synchronizing, online
        case reconnecting(retryIn: Double?)
        case failed(String)

        /// The wire's ConnState.
        public init(_ wire: String) {
            switch wire {
            case "connected": self = .online
            case "binding": self = .synchronizing
            case "connecting", "authenticating": self = .connecting
            case "waiting": self = .reconnecting(retryIn: nil)
            default: self = .offline
            }
        }
    }

    public var id: String { jid }
    public var jid: String
    public var name: String
    public var connection: Connection

    public init(jid: String, name: String, connection: Connection = .online) {
        (self.jid, self.name, self.connection) = (jid, name, connection)
    }
}

public extension Presence {
    /// `presence get`'s `show`: "" is available.
    init(show: String) {
        switch show {
        case "", "chat": self = .online
        case "away", "xa": self = .away
        case "dnd": self = .busy
        default: self = .offline
        }
    }

    /// A chat list row's `presence`: there "" is offline and "available" is
    /// spelled out, the other way round from `presence get`.
    init(chatListShow show: String) {
        self = show.isEmpty ? .offline : Presence(show: show == "available" ? "" : show)
    }
}

public extension Delivery {
    /// An outgoing row's `server_status` and the peer's `remote_status`; the
    /// peer's word wins over the server's.
    init(server: String, remote: String) {
        if server == "failed" {
            self = .failed
        } else if remote == "read" || remote == "displayed" || server == "read" {
            self = .read
        } else if remote == "delivered" || remote == "received" || server == "delivered" {
            self = .delivered
        } else if server == "pending" || server == "uploading" {
            self = .sending
        } else {
            self = .sent
        }
    }
}
