import Foundation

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

/// Someone in an account's roster, as the list's search finds them.
public struct ContactHit: Identifiable, Hashable, Sendable {
    public var id: ChatID
    public var name: String

    public init(id: ChatID, name: String) {
        (self.id, self.name) = (id, name)
    }
}

/// A message the list's search found, drawn as the chat it came from.
public struct MessageHit: Identifiable, Hashable, Sendable {
    public var id: String { "\(chat.account) \(chat.jid) \(key)" }
    public var chat: ChatID
    public var key: Int64
    public var isRoom: Bool
    public var preview: MessagePreview

    public init(chat: ChatID, key: Int64, isRoom: Bool, preview: MessagePreview) {
        (self.chat, self.key, self.isRoom, self.preview) = (chat, key, isRoom, preview)
    }

    public var date: Date { Date(microseconds: key) }
}

/// One page of an account's message search; `next` nil when it is the last.
public struct MessageHitPage: Sendable {
    /// Where the next page starts: the last hit's stamp and chat.
    public struct Cursor: Hashable, Sendable {
        public var key: Int64
        public var chat: String

        public init(key: Int64, chat: String) {
            (self.key, self.chat) = (key, chat)
        }
    }

    public var hits: [MessageHit]
    public var next: Cursor?

    public init(hits: [MessageHit], next: Cursor?) {
        (self.hits, self.next) = (hits, next)
    }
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
    /// Every enabled account's roster, for the search's Contacts.
    public var roster: @MainActor @Sendable () async -> [ContactHit]
    /// A page of the account's stored messages matching `query` (local, as
    /// anotherim-js: an archive search needs a chat). A new search drops the
    /// one before.
    public var searchMessages: @MainActor @Sendable (_ account: String, _ query: String, _ after: MessageHitPage.Cursor?) async throws -> MessageHitPage
    /// Every enabled account's people asking to be contacts (the list shows how
    /// many; New Chat's requests page answers them).
    public var requests: @MainActor @Sendable () async -> [ContactRequest]
    /// Ticks when a request comes, goes or is answered elsewhere.
    public var requestChanges: @MainActor @Sendable () -> AsyncStream<Void>
    /// The user's tags, in their order (the backend's built-ins left out).
    public var tags: @MainActor @Sendable () async -> [ChatTag]
    /// Ticks when the tags change, here or on another device.
    public var tagChanges: @MainActor @Sendable () -> AsyncStream<Void>
    /// Write a tag (a new one when its id is ""), or take it away.
    public var saveTag: @MainActor @Sendable (_ tag: ChatTag) async throws -> Void
    public var removeTag: @MainActor @Sendable (_ id: String) async throws -> Void
    /// A pinned chat to another place among its account's pins (1-based, as `pinned`), the others shifting.
    public var movePinned: @MainActor @Sendable (_ chat: ChatSummary, _ place: Int) async -> Void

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
        setBlocked: @escaping @MainActor @Sendable (ChatSummary, Bool) async throws -> Void,
        roster: @escaping @MainActor @Sendable () async -> [ContactHit] = { [] },
        searchMessages: @escaping @MainActor @Sendable (String, String, MessageHitPage.Cursor?) async throws -> MessageHitPage = { _, _, _ in
            MessageHitPage(hits: [], next: nil)
        },
        requests: @escaping @MainActor @Sendable () async -> [ContactRequest] = { [] },
        requestChanges: @escaping @MainActor @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
        tags: @escaping @MainActor @Sendable () async -> [ChatTag] = { [] },
        tagChanges: @escaping @MainActor @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
        saveTag: @escaping @MainActor @Sendable (ChatTag) async throws -> Void = { _ in },
        removeTag: @escaping @MainActor @Sendable (String) async throws -> Void = { _ in },
        movePinned: @escaping @MainActor @Sendable (ChatSummary, Int) async -> Void = { _, _ in }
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
        self.roster = roster
        self.searchMessages = searchMessages
        self.requests = requests
        self.requestChanges = requestChanges
        self.tags = tags
        self.tagChanges = tagChanges
        self.saveTag = saveTag
        self.removeTag = removeTag
        self.movePinned = movePinned
    }
}
