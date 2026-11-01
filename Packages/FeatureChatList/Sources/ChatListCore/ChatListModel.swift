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
/// above them. Pinned first by their place (a pinned self chat before all),
/// then the latest first. Filters and a search over names, addresses and the
/// last message. The row's second line is typing, else a draft newer than
/// the last message with nothing unread, else the last message.
@MainActor
@Observable
public final class ChatListModel {
    public enum Filter: Hashable, Sendable, CaseIterable {
        case all, unread, groups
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
    public var query = ""
    public private(set) var isLoaded = false
    public private(set) var isSynchronizing = false
    public var error: String?
    /// Moves when a typing indicator should go, so rows look again.
    public private(set) var clock = Date()

    private var rows: [ChatID: ChatSummary] = [:]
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

    public var isEmpty: Bool { rows.isEmpty }

    public func chat(_ id: ChatID) -> ChatSummary? { rows[id] }

    /// Unread messages, muted chats left out.
    public var totalUnread: Int {
        rows.values.filter { $0.mute == nil }.reduce(0) { $0 + $1.unread }
    }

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
        }
    }

    private func matches(_ chat: ChatSummary) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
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

    public func load() async {
        do {
            rows = Dictionary(try await client.load().map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        isLoaded = true
    }

    func apply(_ change: ChatListChange) async {
        switch change {
        case .upsert(let chat): rows[chat.id] = chat
        case .remove(let id): rows[id] = nil
        case .reload: await load()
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

    // MARK: Acting

    public func markRead(_ chat: ChatSummary) async { await client.markRead(chat) }
    public func setPinned(_ chat: ChatSummary, _ pinned: Bool) async { await client.setPinned(chat, pinned) }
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
