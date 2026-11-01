import Foundation

/// How long a chat stays quiet.
public enum MuteDuration: Hashable, Sendable, CaseIterable {
    case hour, eightHours, day, forever

    /// Seconds; nil for until it is turned back on.
    public var seconds: Int? {
        switch self {
        case .hour: 3600
        case .eightHours: 28800
        case .day: 86400
        case .forever: nil
        }
    }
}

/// What changed in the chat list since it was read.
public enum ChatListChange: Hashable, Sendable {
    case upsert(ChatSummary)
    case remove(ChatID)
    /// Read the account's list again.
    case reload(account: String)
    /// A `message ChatState`: `nick` in a room, nil in a 1:1.
    case chatState(ChatID, nick: String?, state: String)
    /// A new message from someone ends their typing.
    case messageFrom(ChatID, nick: String?)
    /// The accounts are catching up with the server.
    case synchronizing(Bool)
}

/// The chat list over every enabled account, as the list screen needs it.
/// `chat` is the row, so a room's calls can add its `?join`.
public struct ChatListClient: Sendable {
    public var load: @MainActor @Sendable () async throws -> [ChatSummary]
    public var changes: @MainActor @Sendable () -> AsyncStream<ChatListChange>
    public var markRead: @MainActor @Sendable (_ chat: ChatSummary) async -> Void
    public var setPinned: @MainActor @Sendable (_ chat: ChatSummary, _ pinned: Bool) async -> Void
    public var mute: @MainActor @Sendable (_ chat: ChatSummary, _ duration: MuteDuration) async -> Void
    /// A 1:1 hears again; a room goes to `level`.
    public var setNotify: @MainActor @Sendable (_ chat: ChatSummary, _ level: NotifyLevel) async -> Void
    public var close: @MainActor @Sendable (_ chat: ChatSummary) async -> Void
    /// Leave a room and close its chat; the bookmark stays, without autojoin.
    public var leave: @MainActor @Sendable (_ chat: ChatSummary) async -> Void
    public var acceptInvitation: @MainActor @Sendable (_ chat: ChatSummary) async throws -> Void
    public var declineInvitation: @MainActor @Sendable (_ chat: ChatSummary) async throws -> Void
    public var setBlocked: @MainActor @Sendable (_ chat: ChatSummary, _ blocked: Bool) async throws -> Void

    public init(
        load: @escaping @MainActor @Sendable () async throws -> [ChatSummary],
        changes: @escaping @MainActor @Sendable () -> AsyncStream<ChatListChange>,
        markRead: @escaping @MainActor @Sendable (ChatSummary) async -> Void,
        setPinned: @escaping @MainActor @Sendable (ChatSummary, Bool) async -> Void,
        mute: @escaping @MainActor @Sendable (ChatSummary, MuteDuration) async -> Void,
        setNotify: @escaping @MainActor @Sendable (ChatSummary, NotifyLevel) async -> Void,
        close: @escaping @MainActor @Sendable (ChatSummary) async -> Void,
        leave: @escaping @MainActor @Sendable (ChatSummary) async -> Void,
        acceptInvitation: @escaping @MainActor @Sendable (ChatSummary) async throws -> Void,
        declineInvitation: @escaping @MainActor @Sendable (ChatSummary) async throws -> Void,
        setBlocked: @escaping @MainActor @Sendable (ChatSummary, Bool) async throws -> Void
    ) {
        self.load = load
        self.changes = changes
        self.markRead = markRead
        self.setPinned = setPinned
        self.mute = mute
        self.setNotify = setNotify
        self.close = close
        self.leave = leave
        self.acceptInvitation = acceptInvitation
        self.declineInvitation = declineInvitation
        self.setBlocked = setBlocked
    }
}
