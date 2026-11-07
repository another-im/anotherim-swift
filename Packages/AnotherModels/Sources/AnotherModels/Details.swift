import AnotherFormat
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
    /// We have more than one account: the page says which this chat is on.
    public var otherAccounts = false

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
    /// We let them see our status before they asked (pre-approval).
    public var preApproved: Bool
    public var blocked: Bool
    /// Their status message.
    public var status: String?

    public init(
        inRoster: Bool = true, rosterName: String = "", ownName: String? = nil, subscription: Contact.Subscription = .mutual,
        requested: Bool = false, asksUs: Bool = false, preApproved: Bool = false, blocked: Bool = false, status: String? = nil
    ) {
        (self.inRoster, self.rosterName, self.ownName, self.subscription) = (inRoster, rosterName, ownName, subscription)
        (self.requested, self.asksUs, self.preApproved, self.blocked, self.status) = (requested, asksUs, preApproved, blocked, status)
    }
}

/// What one may do to someone in a room, as the room grants it to us.
public enum MemberAction: String, CaseIterable, Hashable, Sendable {
    case grantVoice, revokeVoice, makeModerator, revokeModerator, grantMembership, revokeMembership
    case makeAdmin, removeAdmin, makeOwner, kick, ban

    /// Asks first, and offers a reason.
    public var isDestructive: Bool { [.kick, .ban, .revokeMembership].contains(self) }

    /// Asks first: what takes them out, and what hands over the room's running.
    public var asksFirst: Bool { isDestructive || [.makeAdmin, .makeOwner].contains(self) }
}

/// Someone on a room's member list who is not in it now.
public struct AbsentMember: Identifiable, Hashable, Sendable {
    public var id: String { jid }
    public var jid: String
    public var nick: String?
    public var rank: Occupant.Rank
    public var actions: [MemberAction]

    public init(jid: String, nick: String? = nil, rank: Occupant.Rank = .member, actions: [MemberAction] = []) {
        (self.jid, self.nick, self.rank, self.actions) = (jid, nick, rank, actions)
    }
}

/// A room as its page needs it; those in it now are the header's members.
public struct RoomDetails: Hashable, Sendable {
    public var description: String
    public var subject: String
    /// Our nick there.
    public var nick: String
    public var canInvite: Bool
    public var canChangeSubject: Bool
    public var canConfigure: Bool
    public var canSetAvatar: Bool
    public var canDestroy: Bool
    /// What we may do to each one present, by nick.
    public var actions: [String: [MemberAction]]
    /// The member list's people who are not in the room now.
    public var absent: [AbsentMember]
    /// The ban list; nil when we may not see it.
    public var banned: [String]?

    public init(
        description: String = "", subject: String = "", nick: String = "", canInvite: Bool = false, canChangeSubject: Bool = false,
        canConfigure: Bool = false, canSetAvatar: Bool = false, canDestroy: Bool = false, actions: [String: [MemberAction]] = [:],
        absent: [AbsentMember] = [], banned: [String]? = nil
    ) {
        (self.description, self.subject, self.nick, self.canInvite, self.canChangeSubject) = (description, subject, nick, canInvite, canChangeSubject)
        (self.canConfigure, self.canSetAvatar, self.canDestroy, self.actions, self.absent, self.banned) = (canConfigure, canSetAvatar, canDestroy, actions, absent, banned)
    }
}

/// A chat's details page. A failing write throws in the server's words; the
/// page reads the chat again on `changes`.
/// A command someone offers (XEP-0050 ad-hoc): a bot's, a gateway's.
public struct BotCommand: Identifiable, Hashable, Sendable {
    public var id: String { node }
    public var node: String
    public var name: String

    public init(node: String, name: String) { (self.node, self.name) = (node, name) }
}

/// One stage of a running command: its form, its notes, what may come next.
public struct CommandStage: Equatable, Sendable {
    public var session: String
    public var form: DataForm?
    public var notes: [String]
    /// `next`, `prev`, `complete`: the moves the service offers.
    public var actions: [String]
    /// The command is over (completed or cancelled).
    public var done: Bool

    public init(session: String, form: DataForm? = nil, notes: [String] = [], actions: [String] = [], done: Bool = false) {
        (self.session, self.form, self.notes, self.actions, self.done) = (session, form, notes, actions, done)
    }
}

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
    /// Withdraw our unanswered request to see their status.
    public var cancelRequest: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    /// Fetch their picture again, past the cache.
    public var refreshAvatar: @MainActor @Sendable (_ chat: ChatID) async -> Void
    public var setBlocked: @MainActor @Sendable (_ chat: ChatID, _ blocked: Bool) async throws -> Void
    /// Block them and report them to the server as spam (XEP-0377); a server that takes no reports only blocks.
    public var reportSpam: @MainActor @Sendable (_ chat: ChatID) async throws -> Void

    public var mute: @MainActor @Sendable (_ chat: ChatID, _ duration: MuteDuration) async -> Void
    public var setNotify: @MainActor @Sendable (_ chat: ChatID, _ level: NotifyLevel) async -> Void
    public var setEncrypted: @MainActor @Sendable (_ chat: ChatID, _ on: Bool) async throws -> Void
    /// The commands they offer (XEP-0050), none for most people.
    public var commands: @MainActor @Sendable (_ chat: ChatID) async -> [BotCommand]
    /// Run a command's stage: the first names only the node; later ones the move and the answers. `cancel` ends it.
    public var runCommand: @MainActor @Sendable (_ chat: ChatID, _ node: String, _ stage: CommandStage?, _ action: String?, _ answers: [String: [String]]) async throws -> CommandStage
    /// The chat's disappearing-messages timer, in seconds; 0 turns it off.
    public var setEphemeral: @MainActor @Sendable (_ chat: ChatID, _ seconds: Int) async throws -> Void

    public var setSubject: @MainActor @Sendable (_ chat: ChatID, _ subject: String) async throws -> Void
    public var setNick: @MainActor @Sendable (_ chat: ChatID, _ nick: String) async throws -> Void
    /// The addresses the room refused, with its words.
    public var invite: @MainActor @Sendable (_ chat: ChatID, _ jids: [String]) async -> [String: String]
    /// Leave the room; its bookmark stays, without autojoin.
    public var leave: @MainActor @Sendable (_ chat: ChatID) async -> Void
    /// Leave and forget the room, its history with it.
    public var removeRoom: @MainActor @Sendable (_ chat: ChatID) async -> Void

    /// An action on someone: `nick` when present, `jid` (bare) for what is set on the address.
    public var perform: @MainActor @Sendable (_ chat: ChatID, _ action: MemberAction, _ nick: String, _ jid: String, _ reason: String?) async throws -> Void
    public var unban: @MainActor @Sendable (_ chat: ChatID, _ jid: String) async throws -> Void
    /// The room's settings form, as the server has it now.
    public var roomForm: @MainActor @Sendable (_ chat: ChatID) async throws -> DataForm
    /// Send the answers of the form `roomForm` gave; only the changed ones go.
    public var saveRoomForm: @MainActor @Sendable (_ chat: ChatID, _ answers: [String: [String]]) async throws -> Void
    /// A picture's bytes (any format the platform reads), or nil to remove it.
    public var setRoomAvatar: @MainActor @Sendable (_ chat: ChatID, _ image: Data?) async throws -> Void
    /// Close the room for everyone.
    public var destroyRoom: @MainActor @Sendable (_ chat: ChatID, _ reason: String) async throws -> Void
    /// Into the room's call going on, or a new one (the conversation's).
    public var groupCall: @MainActor @Sendable (_ chat: ChatID, _ video: Bool) async throws -> Void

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
        setEncrypted: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void,
        setSubject: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        setNick: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        invite: @escaping @MainActor @Sendable (ChatID, [String]) async -> [String: String],
        leave: @escaping @MainActor @Sendable (ChatID) async -> Void,
        removeRoom: @escaping @MainActor @Sendable (ChatID) async -> Void,
        perform: @escaping @MainActor @Sendable (ChatID, MemberAction, String, String, String?) async throws -> Void,
        unban: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        roomForm: @escaping @MainActor @Sendable (ChatID) async throws -> DataForm,
        saveRoomForm: @escaping @MainActor @Sendable (ChatID, [String: [String]]) async throws -> Void,
        setRoomAvatar: @escaping @MainActor @Sendable (ChatID, Data?) async throws -> Void,
        destroyRoom: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void,
        cancelRequest: @escaping @MainActor @Sendable (ChatID) async throws -> Void = { _ in },
        refreshAvatar: @escaping @MainActor @Sendable (ChatID) async -> Void = { _ in },
        groupCall: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void = { _, _ in },
        reportSpam: @escaping @MainActor @Sendable (ChatID) async throws -> Void = { _ in },
        setEphemeral: @escaping @MainActor @Sendable (ChatID, Int) async throws -> Void = { _, _ in },
        commands: @escaping @MainActor @Sendable (ChatID) async -> [BotCommand] = { _ in [] },
        runCommand: @escaping @MainActor @Sendable (ChatID, String, CommandStage?, String?, [String: [String]]) async throws -> CommandStage = { _, _, _, _, _ in
            CommandStage(session: "", done: true)
        }
    ) {
        (self.details, self.changes, self.rename, self.requestSubscription, self.setSharing) = (details, changes, rename, requestSubscription, setSharing)
        (self.removeContact, self.setBlocked, self.mute, self.setNotify, self.setEncrypted) = (removeContact, setBlocked, mute, setNotify, setEncrypted)
        (self.setSubject, self.setNick, self.invite, self.leave, self.removeRoom) = (setSubject, setNick, invite, leave, removeRoom)
        (self.perform, self.unban, self.roomForm, self.saveRoomForm, self.setRoomAvatar, self.destroyRoom) = (perform, unban, roomForm, saveRoomForm, setRoomAvatar, destroyRoom)
        (self.cancelRequest, self.refreshAvatar, self.groupCall, self.reportSpam) = (cancelRequest, refreshAvatar, groupCall, reportSpam)
        self.setEphemeral = setEphemeral
        self.commands = commands
        self.runCommand = runCommand
    }
}
