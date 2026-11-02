import Foundation

/// What a chat's details page shows beyond its header: the roster's word on
/// a contact, a room's description and our place in it, the chat's mute.
public struct ChatDetails: Hashable, Sendable {
    /// The conversation's header: title, presence or members, encryption, blocking.
    public var header: ChatHeader
    public var mute: Mute?
    /// A room's level; nil for a 1:1.
    public var notify: NotifyLevel?
    /// A 1:1 with someone else; nil for a room and the chat with oneself.
    public var contact: ContactDetails?
    public var room: RoomDetails?

    public init(header: ChatHeader, mute: Mute? = nil, notify: NotifyLevel? = nil, contact: ContactDetails? = nil, room: RoomDetails? = nil) {
        (self.header, self.mute, self.notify, self.contact, self.room) = (header, mute, notify, contact, room)
    }
}

/// The peer of a 1:1, as the roster and they themselves describe them.
public struct ContactDetails: Hashable, Sendable {
    public var inRoster: Bool
    /// The roster's name; "" when none was given.
    public var rosterName: String
    /// The name they give themselves (nick, vCard), when it differs from the title.
    public var ownName: String?
    public var subscription: Contact.Subscription
    /// Our request to see them waits.
    public var requested: Bool
    /// Their request to see us waits.
    public var asksUs: Bool
    public var blocked: Bool
    /// Their status message.
    public var status: String?

    public init(
        inRoster: Bool = true, rosterName: String = "", ownName: String? = nil, subscription: Contact.Subscription = .mutual,
        requested: Bool = false, asksUs: Bool = false, blocked: Bool = false, status: String? = nil
    ) {
        (self.inRoster, self.rosterName, self.ownName, self.subscription) = (inRoster, rosterName, ownName, subscription)
        (self.requested, self.asksUs, self.blocked, self.status) = (requested, asksUs, blocked, status)
    }
}

/// A room as its page needs it; the members are the header's.
public struct RoomDetails: Hashable, Sendable {
    public var description: String
    public var subject: String
    /// Our nick there.
    public var nick: String
    public var canInvite: Bool
    public var canChangeSubject: Bool

    public init(description: String = "", subject: String = "", nick: String = "", canInvite: Bool = false, canChangeSubject: Bool = false) {
        (self.description, self.subject, self.nick, self.canInvite, self.canChangeSubject) = (description, subject, nick, canInvite, canChangeSubject)
    }
}

/// A chat's details page. A failing write throws in the server's words; the
/// page reads the chat again on `changes`.
public struct ChatDetailsClient: Sendable {
    public var details: @MainActor @Sendable (_ chat: ChatID) async -> ChatDetails
    /// Something the page shows changed.
    public var changes: @MainActor @Sendable (_ chat: ChatID) -> AsyncStream<Void>

    public var rename: @MainActor @Sendable (_ chat: ChatID, _ name: String) async throws -> Void
    /// Into the roster, asking to see their status.
    public var requestSubscription: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    /// Let them see our status (answering their request), or stop.
    public var setSharing: @MainActor @Sendable (_ chat: ChatID, _ shared: Bool) async throws -> Void
    public var removeContact: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    public var setBlocked: @MainActor @Sendable (_ chat: ChatID, _ blocked: Bool) async throws -> Void

    public var mute: @MainActor @Sendable (_ chat: ChatID, _ duration: MuteDuration) async -> Void
    public var setNotify: @MainActor @Sendable (_ chat: ChatID, _ level: NotifyLevel) async -> Void
    public var setEncrypted: @MainActor @Sendable (_ chat: ChatID, _ on: Bool) async -> Void

    public var setSubject: @MainActor @Sendable (_ chat: ChatID, _ subject: String) async throws -> Void
    public var setNick: @MainActor @Sendable (_ chat: ChatID, _ nick: String) async throws -> Void
    /// The addresses the room refused, with its words.
    public var invite: @MainActor @Sendable (_ chat: ChatID, _ jids: [String]) async -> [String: String]
    /// Leave the room; its bookmark stays, without autojoin.
    public var leave: @MainActor @Sendable (_ chat: ChatID) async -> Void
    /// Leave and forget the room, its history with it.
    public var removeRoom: @MainActor @Sendable (_ chat: ChatID) async -> Void

    public init(
        details: @escaping @MainActor @Sendable (ChatID) async -> ChatDetails,
        changes: @escaping @MainActor @Sendable (ChatID) -> AsyncStream<Void>,
        rename: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        requestSubscription: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        setSharing: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void,
        removeContact: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        setBlocked: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void,
        mute: @escaping @MainActor @Sendable (ChatID, MuteDuration) async -> Void,
        setNotify: @escaping @MainActor @Sendable (ChatID, NotifyLevel) async -> Void,
        setEncrypted: @escaping @MainActor @Sendable (ChatID, Bool) async -> Void,
        setSubject: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        setNick: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        invite: @escaping @MainActor @Sendable (ChatID, [String]) async -> [String: String],
        leave: @escaping @MainActor @Sendable (ChatID) async -> Void,
        removeRoom: @escaping @MainActor @Sendable (ChatID) async -> Void
    ) {
        (self.details, self.changes, self.rename, self.requestSubscription, self.setSharing) = (details, changes, rename, requestSubscription, setSharing)
        (self.removeContact, self.setBlocked, self.mute, self.setNotify, self.setEncrypted) = (removeContact, setBlocked, mute, setNotify, setEncrypted)
        (self.setSubject, self.setNick, self.invite, self.leave, self.removeRoom) = (setSubject, setNick, invite, leave, removeRoom)
    }
}
