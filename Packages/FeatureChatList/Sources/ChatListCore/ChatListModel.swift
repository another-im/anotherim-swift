import AnotherModels
import Foundation
import Observation

/// Who is typing where, by anotherim-js's rules (`state/typing.ts`):
/// `composing` starts it and holds for a minute at most; `paused` or `active`
/// let it linger three seconds; `inactive`, `gone` or a message from them ends it.
public struct TypingTracker: Sendable {
    public static let linger: TimeInterval = 3
    public static let stale: TimeInterval = 60

    private struct Key: Hashable, Sendable {
        let chat: ChatID
        let nick: String
    }

    private var until: [Key: Date] = [:]

    public init() {}

    public mutating func apply(_ change: ChatListChange, now: Date) {
        switch change {
        case .chatState(let chat, let nick, let state):
            let key = Key(chat: chat, nick: nick ?? "")
            switch state {
            case "composing": until[key] = now.addingTimeInterval(Self.stale)
            case "paused", "active": if until[key] != nil { until[key] = now.addingTimeInterval(Self.linger) }
            default: until[key] = nil
            }

        case .messageFrom(let chat, let nick):
            until[Key(chat: chat, nick: nick ?? "")] = nil

        default:
            break
        }
    }

    /// Who types in the chat now: nicks in a room, `[""]` for the peer of a 1:1.
    public func typing(in chat: ChatID, now: Date) -> [String] {
        until.filter { $0.key.chat == chat && $0.value > now }.map(\.key.nick).sorted()
    }

    /// When the next one stops, to look again then.
    public func nextExpiry(after now: Date) -> Date? {
        until.values.filter { $0 > now }.min()
    }
}

/// The chat list: every enabled account's chats, a section each, invitations
/// and contact requests above them. Pinned first by their place (a pinned self chat before all),
/// then the latest first. Filters and a search over names, addresses and the
/// last message. The row's second line is typing, else a draft newer than
/// the last message with nothing unread, else the last message.
@MainActor
@Observable
public final class ChatListModel {
    public enum Filter: Hashable, Sendable {
        case all, unread, groups
        /// One of the user's tags, by id.
        case tag(String)
    }

    /// The second line of a row.
    public enum Line: Equatable, Sendable {
        case typing([String])
        case draft(String)
        case message(MessagePreview)
        case empty
    }

    public struct Section: Identifiable, Equatable, Sendable {
        public var id: String { account }
        public let account: String
        public let chats: [ChatSummary]
    }

    public var filter = Filter.all
    /// The user's tags, in their order.
    public private(set) var tags: [ChatTag] = []
    public var query = ""
    public private(set) var isLoaded = false
    public private(set) var isSynchronizing = false
    /// An action that failed, in the backend's words.
    public var error: String?
    /// Why the list could not be read; nil once it was.
    public private(set) var loadError: String?
    /// People asking to be contacts, every account's.
    public private(set) var requests: [ContactRequest] = []
    /// Moves when a typing indicator should go, so rows look again.
    public private(set) var clock = Date()

    /// The search's messages, newest first, every account's.
    public private(set) var messageHits: [MessageHit] = []
    public private(set) var isSearchingMessages = false
    public private(set) var messageSearchFailed = false

    private var rows: [ChatID: ChatSummary] = [:]
    private var roster: [ContactHit]?
    /// Accounts with another page of hits, and where it starts.
    private var cursors: [String: MessageHitPage.Cursor] = [:]
    private var searchGeneration = 0
    private var tracker = TypingTracker()
    private let client: ChatListClient
    private let now: () -> Date
    private var expiry: Task<Void, Never>?

    public init(client: ChatListClient, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.now = now
        clock = now()
    }

    // MARK: Reading

    public var invitations: [ChatSummary] {
        rows.values.filter(\.invited).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    public var sections: [Section] {
        let shown = rows.values.filter { !$0.invited && passesFilter($0) && matches($0) }
        return Dictionary(grouping: shown, by: \.id.account)
            .map { Section(account: $0.key, chats: Self.ordered($0.value)) }
            .sorted { $0.account < $1.account }
    }

    /// Account headings only when chats of more than one account are listed.
    public var showsAccounts: Bool {
        Set(rows.values.map(\.id.account)).count > 1
    }

    public var isEmpty: Bool { rows.isEmpty && requests.isEmpty }

    public func chat(_ id: ChatID) -> ChatSummary? { rows[id] }

    /// Unread messages, muted chats left out.
    public var totalUnread: Int { unreadByChat.values.reduce(0, +) }

    /// The chats with unread messages, muted ones left out: the app icon's count.
    public var unreadByChat: [ChatID: Int] {
        rows.compactMapValues { $0.mute == nil && $0.unread > 0 ? $0.unread : nil }
    }

    /// What a chat is called here: its row's title, the roster's name, else the address's name.
    public func title(of id: ChatID) -> String {
        if let row = rows[id] { return row.title }
        if let name = roster?.first(where: { $0.id == id })?.name, !name.isEmpty { return name }
        return id.jid.split(separator: "@").first.map(String.init) ?? id.jid
    }

    /// Roster contacts the search finds that are no row of the list (anotherim-js's
    /// "Contacts": never written to, or closed), by name.
    public var contactHits: [ContactHit] {
        let query = trimmedQuery
        guard !query.isEmpty, let roster else { return [] }
        return roster
            .filter { rows[$0.id] == nil && ($0.name.localizedStandardContains(query) || $0.id.jid.localizedStandardContains(query)) }
            .sorted { ($0.name.isEmpty ? $0.id.jid : $0.name).localizedStandardCompare($1.name.isEmpty ? $1.id.jid : $1.name) == .orderedAscending }
    }

    public var hasMoreMessages: Bool { !cursors.isEmpty }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func line(for chat: ChatSummary) -> Line {
        let typing = tracker.typing(in: chat.id, now: clock)
        if !typing.isEmpty { return .typing(typing) }
        let draftIsNewer = (chat.draftDate ?? .distantPast) >= (chat.date ?? .distantPast)
        if let draft = chat.draft?.trimmingCharacters(in: .whitespacesAndNewlines), !draft.isEmpty, chat.unread == 0, draftIsNewer {
            return .draft(String(draft.split(separator: "\n", maxSplits: 1).first ?? ""))
        }
        if let last = chat.last { return .message(last) }
        return .empty
    }

    /// Pinned first, by place, a pinned self chat before them; then the latest; then the address.
    public nonisolated static func ordered(_ chats: [ChatSummary]) -> [ChatSummary] {
        chats.sorted { lhs, rhs in
            let (leftPinned, rightPinned) = (lhs.pinned > 0, rhs.pinned > 0)
            if leftPinned != rightPinned { return leftPinned }
            if leftPinned {
                if lhs.isSelf != rhs.isSelf { return lhs.isSelf }
                if lhs.pinned != rhs.pinned { return lhs.pinned < rhs.pinned }
            }
            let (left, right) = (lhs.date ?? .distantPast, rhs.date ?? .distantPast)
            if left != right { return left > right }
            return lhs.id.jid < rhs.id.jid
        }
    }

    private func passesFilter(_ chat: ChatSummary) -> Bool {
        switch filter {
        case .all: true
        case .unread: chat.unread > 0 || chat.unreadMentions > 0
        case .groups: chat.isRoom
        case .tag(let id): tags.first { $0.id == id }?.filter.matches(chat) ?? true
        }
    }

    /// Every chat a tag may choose: the list's rows, by title.
    public var allChats: [ChatSummary] {
        rows.values.filter { !$0.invited }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Read the tags, then again on every change until the task is cancelled; a tag gone takes the list back to All.
    public func watchTags() async {
        let changes = client.tagChanges()
        await readTags()
        for await _ in changes { await readTags() }
    }

    private func readTags() async {
        tags = await client.tags()
        if case .tag(let id) = filter, !tags.contains(where: { $0.id == id }) { filter = .all }
    }

    public func save(_ tag: ChatTag) async {
        do { try await client.saveTag(tag) } catch { self.error = error.localizedDescription }
        await readTags()
    }

    public func remove(_ tag: ChatTag) async {
        do { try await client.removeTag(tag.id) } catch { self.error = error.localizedDescription }
        await readTags()
    }

    private func matches(_ chat: ChatSummary) -> Bool {
        let query = trimmedQuery
        guard !query.isEmpty else { return true }
        return [chat.title, chat.id.jid, chat.last?.text ?? ""].contains { $0.localizedStandardContains(query) }
    }

    // MARK: Following

    /// Load, then follow every change until the task is cancelled.
    public func watch() async {
        await load()
        for await change in client.changes() {
            await apply(change)
        }
    }

    /// Read the list; a failure is `loadError`, and an alert too when there are rows to keep showing.
    public func load() async {
        do {
            rows = Dictionary(try await client.load().map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            loadError = nil
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
            if !rows.isEmpty { self.error = loadError }
        }
        isLoaded = true
    }

    /// Read the requests, then again on every change until the task is cancelled.
    public func watchRequests() async {
        let changes = client.requestChanges()
        requests = await client.requests()
        for await _ in changes {
            requests = await client.requests()
        }
    }

    func apply(_ change: ChatListChange) async {
        switch change {
        case .upsert(let chat): rows[chat.id] = chat
        case .remove(let id): rows[id] = nil

        case .reload:
            roster = nil
            await load()

        case .synchronizing(let on): isSynchronizing = on

        case .chatState, .messageFrom:
            tracker.apply(change, now: now())
            refreshClock()
        }
    }

    /// Look again now, and when the next indicator should go.
    private func refreshClock() {
        clock = now()
        expiry?.cancel()
        guard let next = tracker.nextExpiry(after: clock) else { return }
        let wait = next.timeIntervalSince(clock)
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait + 0.05))
            guard !Task.isCancelled else { return }
            self?.refreshClock()
        }
    }

    // MARK: Searching

    /// Search for the query now, once typing has paused (150 ms, as
    /// anotherim-js): the roster once, each account's first page of messages.
    /// A newer call, or an empty query, drops what this one would show.
    public func search(debounce: Duration = .milliseconds(150)) async {
        searchGeneration += 1
        let generation = searchGeneration
        let query = trimmedQuery
        guard !query.isEmpty else {
            (messageHits, cursors, isSearchingMessages, messageSearchFailed) = ([], [:], false, false)
            return
        }
        try? await Task.sleep(for: debounce)
        guard !Task.isCancelled, generation == searchGeneration else { return }
        if roster == nil { roster = await client.roster() }
        isSearchingMessages = true
        messageSearchFailed = false
        var hits: [MessageHit] = []
        var next: [String: MessageHitPage.Cursor] = [:]
        for account in Set(rows.keys.map(\.account)).sorted() {
            do {
                let page = try await client.searchMessages(account, query, nil)
                hits += page.hits
                next[account] = page.next
            } catch {
                messageSearchFailed = !(error is CancellationError)
            }
            guard generation == searchGeneration else { return }
        }
        messageHits = hits.sorted { $0.key > $1.key }
        cursors = next
        isSearchingMessages = false
    }

    /// The next page of every account that has one.
    public func loadMoreMessages() async {
        guard !isSearchingMessages, !cursors.isEmpty else { return }
        let generation = searchGeneration
        let query = trimmedQuery
        isSearchingMessages = true
        var hits: [MessageHit] = []
        var next: [String: MessageHitPage.Cursor] = [:]
        for (account, cursor) in cursors.sorted(by: { $0.key < $1.key }) {
            do {
                let page = try await client.searchMessages(account, query, cursor)
                hits += page.hits
                next[account] = page.next
            } catch {
                messageSearchFailed = !(error is CancellationError)
            }
            guard generation == searchGeneration else { return }
        }
        messageHits += hits.sorted { $0.key > $1.key }
        cursors = next
        isSearchingMessages = false
    }

    // MARK: Acting

    public func markRead(_ chat: ChatSummary) async { await client.markRead(chat) }
    public func setPinned(_ chat: ChatSummary, _ pinned: Bool) async { await client.setPinned(chat, pinned) }

    /// The pinned chat's neighbour up (-1) or down (+1) among its account's
    /// pins, as the list draws them; nil at either end, or for one unpinned.
    public func pinnedNeighbour(of chat: ChatSummary, _ step: Int) -> ChatSummary? {
        // The chat with ourselves goes first whatever its place: it does not move, nor do others past it.
        guard chat.pinned > 0, !chat.isSelf else { return nil }
        let pins = Self.ordered(rows.values.filter { $0.id.account == chat.id.account && $0.pinned > 0 && !$0.isSelf })
        guard let index = pins.firstIndex(where: { $0.id == chat.id }), pins.indices.contains(index + step) else { return nil }
        return pins[index + step]
    }

    /// Swap places with the neighbour up or down.
    public func movePinned(_ chat: ChatSummary, _ step: Int) async {
        guard let other = pinnedNeighbour(of: chat, step) else { return }
        await client.movePinned(chat, other.pinned)
    }
    public func mute(_ chat: ChatSummary, for duration: MuteDuration) async { await client.mute(chat, duration) }
    public func setNotify(_ chat: ChatSummary, _ level: NotifyLevel) async { await client.setNotify(chat, level) }
    public func close(_ chat: ChatSummary) async { await client.close(chat) }
    public func leave(_ chat: ChatSummary) async { await client.leave(chat) }

    public func accept(_ chat: ChatSummary) async {
        await perform { try await $0.acceptInvitation(chat) }
    }

    public func decline(_ chat: ChatSummary) async {
        await perform { try await $0.declineInvitation(chat) }
    }

    public func setBlocked(_ chat: ChatSummary, _ blocked: Bool) async {
        await perform { try await $0.setBlocked(chat, blocked) }
    }

    private func perform(_ action: @MainActor (ChatListClient) async throws -> Void) async {
        do {
            try await action(client)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
