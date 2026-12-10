// The view model's extensions read its private state; splitting them over files
// would make that state module-internal for the sake of a line count.
// swiftlint:disable file_length

import Combine
import Foundation
import SwiftUI
@preconcurrency import UserNotifications

/// One row of the chat list: an account's `ChatEntry` with the JIDs the
/// screens address it by and the name it is drawn under, worked out once
/// when the row lands rather than on every draw. The list keeps its rows
/// as these, so an unchanged row compares equal at once (`ChatEntry.==`).
struct ChatListItem: Identifiable, Equatable, Sendable {
    let owner: BareJID
    let entry: ChatEntry
    let id: String
    /// The bare JID the chat is with (a room's `?join` taken off).
    let peer: BareJID?
    let isSelfChat: Bool
    /// The backend's name, else the localpart (web's `chat-list.ts`,
    /// `c.name || shortJid(c.jid)`); the notes' own name for the self chat.
    let displayName: String

    init(owner: BareJID, entry: ChatEntry) {
        self.owner = owner
        self.entry = entry
        id = "\(owner.rawValue)|\(entry.jid)"
        peer = try? BareJID(chat: entry.jid)
        isSelfChat = entry.selfChat || entry.bareJID == owner.rawValue
        let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSelfChat {
            displayName = String(localized: .chatsListSelfNotes)
        } else if !name.isEmpty {
            displayName = name
        } else {
            displayName = peer?.localpart ?? entry.bareJID
        }
    }
}

/// The chat list over Tacky's `chatlist` module: `chatlist get` per enabled
/// account, kept live by `chatlist Item` / `Remove` / `Changed`, the block
/// list beside it (NOTIFY.md §4), and the mute mirror fed after every full
/// read (NOTIFY.md §2, TACKY-MIGRATION.md §8.3).
///
/// As web's store (`#rowsIn`, `#takeChats`): every row the backend gave is
/// kept, listed or not, and `isListed` is applied only when drawing; the
/// rows of a burst land together (one sort, one recount, one publish); and a
/// `chatlist get` answer is one step of the same ordered path, the rows
/// that landed while it was out laid again on top of it, so an older
/// answer never undoes a newer row.
@MainActor
final class ChatsListViewModel: ObservableObject {
    /// The rows on screen, per account, filtered and sorted.
    @Published private(set) var chats: [BareJID: [ChatListItem]] = [:]
    @Published private(set) var totalUnreadCount: UInt64 = 0
    /// the same by chat thread (`AppPushThread`), for the app icon
    @Published private(set) var unreadByThread: [String: Int] = [:]
    @Published private(set) var hasLoaded = false {
        didSet { if hasLoaded, !oldValue { appEnv.showUnread(unreadByThread) } }
    }
    @Published private(set) var isRefreshing = false
    @Published private(set) var isSynchronizing = false
    @Published private(set) var loadError: String?
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
            scheduleMessageSearch()
        }
    }
    /// the workspaces: everything, then the user's own, kept on this device (`ChatWorkspaceStore`)
    @Published private(set) var workspaces: [ChatWorkspace] = [.everything]
    /// the workspace drawn, this device's choice
    @Published private(set) var activeWorkspaceID = ChatWorkspace.everythingID
    /// a workspace the rail asks the list to make or change
    @Published var workspaceEditRequest: ChatWorkspaceEditRequest?
    /// the tabs inside the workspace: all, unread, groups, then each contact group its chats are in
    @Published private(set) var folders: [ChatListFolder] = ChatListFolder.builtIn
    /// The tab drawn; a search ignores it.
    @Published private(set) var activeFolderID = ChatListFolder.allID
    /// Per folder, how many of its chats have something unread that alerts.
    @Published private(set) var folderUnreadCounts: [String: Int] = [:]
    /// the same per workspace, for the title menu
    @Published private(set) var workspaceUnreadCounts: [String: Int] = [:]
    /// Messages the search found (`message search`, local), newest first.
    @Published private(set) var messageHits: [ChatListMessageHit] = []
    /// Strangers whose messages were dropped, a notice each over the chats (BlockedStrangers.swift).
    @Published private(set) var blockedStrangers = BlockedStrangers() {
        didSet { rebuildLines() }
    }
    /// the accounts whose strangers' notices are all shown, not the first few alone
    @Published private(set) var strangersExpanded: Set<BareJID> = []
    /// the list as one flat run of rows, the accounts' titles and the strangers among them, worked out where what
    /// it shows changes, not on every publish
    @Published private(set) var lines: [ChatListLine] = []

    /// How long a burst of rows gathers before it lands: one frame (web's
    /// batch.ts `BATCH_MS`).
    nonisolated static let batchDelay: Duration = .milliseconds(16)
    /// How far apart the bursts of a steady stream land (web's batch.ts
    /// `STEADY_MS`): a catch-up's rows, one every few tens of milliseconds,
    /// redrew the list for each one.
    nonisolated static let steadyGap: Duration = .milliseconds(250)

    /// How long a `chatlist Changed` waits before the list is read, so the
    /// ones that come together (a connect's roster and bookmark clears) are one read.
    nonisolated static let reloadDelay: Duration = .milliseconds(50)

    /// How fresh a full read keeps a session that comes up from reading the list again.
    nonisolated static let reseedFreshness: Duration = .seconds(1)

    /// One row change, in the order the events came.
    enum RowChange: Equatable, Sendable {
        case item(ChatEntry)
        case remove(jid: String)
        /// `message Cleared`: the chat's history left the view (`""`: every chat's).
        case cleared(jid: String)
    }

    private let appEnv: AppEnvironment
    /// Every row the backend gave, per account, unsorted and unfiltered:
    /// a row the list does not draw (`isListed`) is kept all the same.
    private var allChats: [BareJID: [String: ChatListItem]] = [:]
    /// the tabs beside the shown one as the swipe drew them, until the rows change (`linesShown`)
    private var neighborLines: [String: [ChatListLine]] = [:]
    private var blockedJIDs: [BareJID: Set<String>] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var readyOwners: Set<BareJID> = []
    private var synchronizingOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?
    private var draftListener: UUID?
    private var reloadTasks: [BareJID: Task<Void, Never>] = [:]
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0
    /// The burst gathering, oldest first, and the run that lands it.
    private var pendingChanges: [(owner: BareJID, change: RowChange)] = []
    private var flushTask: Task<Void, Never>?
    /// When the last timed burst landed (`flushWait`).
    private var lastTimedFlush: ContinuousClock.Instant?
    /// The changes that landed while a `chatlist get` of the account was out:
    /// laid again over its answer (`loadChats`).
    private var reloadLogs: [BareJID: [RowChange]] = [:]
    private var reloadsInFlight: [BareJID: Int] = [:]
    private var reloadTicket: UInt64 = 0
    private var landedTicket: [BareJID: UInt64] = [:]
    /// The answer that landed last per account (`chatListRead`'s `read`), and
    /// when: a shared read lands once, and a session coming up right after
    /// a full read does not ask again. Forgotten when a read fails or comes
    /// back empty, so the next `connected` reseeds.
    private var landedRead: [BareJID: (read: Int, at: ContinuousClock.Instant)] = [:]
    /// a room's channels change its row's grouping (`listItems`)
    private var muc2Watch: AnyCancellable?
    /// The chats whose read point moved since the last burst landed, as their
    /// notification threads: withdrawn together when it lands (`flushChanges`).
    private var pendingReadThreads: Set<String> = []
    /// Where those threads go; a test looks instead of the notification centre.
    var withdrawNotifications: @MainActor (Set<String>) -> Void = { ChatNotificationWithdrawal.withdraw(threads: $0) }
    /// The soonest timed mute among the rows, and the run that recounts when
    /// it ends (anotherim-js's unread.ts: "a timed mute running out puts its
    /// count back"); a folder filtering on `muted` is redrawn with it.
    private var muteExpiry: Date?
    private var muteExpiryTask: Task<Void, Never>?
    private var messageSearchTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
        flushTask?.cancel()
        muteExpiryTask?.cancel()
        messageSearchTask?.cancel()
        for task in reloadTasks.values {
            task.cancel()
        }
    }

    var hasVisibleRows: Bool {
        chats.values.contains { !$0.isEmpty }
    }

    var hasAnyChats: Bool {
        allChats.contains { owner, rows in
            rows.values.contains { ChatsListViewModel.isListed($0.entry, draft: draftWords($0)) && !isBlocked($0.entry.bareJID, owner: owner) }
        }
    }

    /// The row's name (`ChatListItem.displayName`). Nothing is asked per
    /// row: `ChatEntry.name` already carries the roster name, the nick a
    /// person publishes or carried, a room's bookmark or disco name, and a
    /// changed nick comes back as the row (`chatlist Item`).
    func displayName(for item: ChatListItem) -> String {
        item.displayName
    }

    func dismissStranger(_ jid: BareJID, owner: BareJID) {
        blockedStrangers.dismiss(jid, account: owner)
    }

    func toggleStrangers(_ owner: BareJID) {
        if strangersExpanded.contains(owner) { strangersExpanded.remove(owner) } else { strangersExpanded.insert(owner) }
        rebuildLines()
    }

    /// What a stranger's notice calls them: the name a chat of ours gives them, else their address.
    func strangerName(_ jid: BareJID, owner: BareJID) -> String {
        let name = entry(owner: owner, jid: jid.rawValue)?.name ?? ""
        return name.isEmpty ? jid.rawValue : name
    }

    func isBlocked(_ item: ChatListItem) -> Bool {
        isBlocked(item.entry.bareJID, owner: item.owner)
    }

    /// A screen that opens a chat with only a JID: the row, when the list has it.
    func entry(owner: BareJID, jid: String) -> ChatEntry? {
        allChats[owner]?[jid]?.entry
    }

    // MARK: - Lifecycle

    func activate() async {
        await refresh()
    }

    /// the chat's draft as the account's sync store holds it, for the row's "Draft:" line
    func draft(for item: ChatListItem) -> SyncValue? {
        appEnv.sync.value(item.owner, ChatDrafts.key(item.entry.jid))
    }

    /// its words: a chat with nothing but a draft is a conversation
    private func draftWords(_ item: ChatListItem) -> String {
        ChatDrafts.words(draft(for: item))
    }

    func accountsDidChange() async {
        accountScopeGeneration &+= 1
        await refresh()
    }

    func refresh() async {
        guard !isRefreshing else {
            refreshRequested = true
            return
        }

        repeat {
            refreshRequested = false
            isRefreshing = true

            do {
                let runtime = try appEnv.xmppRuntime()
                await startEventsIfNeeded(runtime: runtime)
                if draftListener == nil {
                    draftListener = appEnv.sync.listen(prefix: ChatDrafts.prefix) { [weak self] _ in
                        self?.objectWillChange.send()
                        self?.applyFilter()
                    }
                }
                try await loadAll(runtime: runtime)
                await loadFolders()
                loadError = nil
                hasLoaded = true
            } catch is CancellationError {
                isRefreshing = false
                return
            } catch {
                loadError = XMPPError.from(error).message
                hasLoaded = true
            }

            isRefreshing = false
        } while refreshRequested && !Task.isCancelled
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        if let draftListener {
            appEnv.sync.forget(draftListener)
            self.draftListener = nil
        }
        flushChanges()
        for task in reloadTasks.values {
            task.cancel()
        }
        reloadTasks.removeAll()
        synchronizingOwners.removeAll()
        updateSynchronizingState()
    }

    // MARK: - Row actions

    func block(_ item: ChatListItem) async {
        guard !item.isSelfChat, let api = try? appEnv.api() else { return }
        // No error surface on the list; `blocking Changed` redraws either way.
        try? await api.block(item.owner.rawValue, jids: [item.entry.bareJID])
    }

    func unblock(_ item: ChatListItem) async {
        guard let api = try? appEnv.api() else { return }
        try? await api.unblock(item.owner.rawValue, jids: [item.entry.bareJID])
    }

    /// A row's level from its Notifications menu (`ChatNotifyLevel(entry:)` says the one in force).
    func setNotify(_ item: ChatListItem, _ choice: ChatNotifyChoice) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.apply(choice, api: api, owner: item.owner, jid: item.entry.jid)
    }

    func mute(_ item: ChatListItem, choice: MuteChoice) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.mute(api: api, owner: item.owner, jid: item.entry.jid, choice: choice)
    }

    func unmute(_ item: ChatListItem) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.unmute(api: api, owner: item.owner, jid: item.entry.jid)
    }

    /// "Mark as read" from the row: the read point moves to the newest
    /// message as if the chat had been read to its end (`ChatViewModel`'s
    /// `markReadIfReading`); the backend's row brings the count down.
    func markRead(_ item: ChatListItem) async {
        // Marked unread with nothing really unread: only the mark goes.
        if item.entry.unread == 0, item.entry.markedUnread {
            return (try? await appEnv.api().chatlistMarkUnread(item.owner.rawValue, jid: item.entry.jid, on: false)) ?? ()
        }
        // The newest message's row, named by its id. A mark goes with the
        // read (libtacky takes it away on `mark_own_read`).
        guard item.entry.unread > 0, !isBlocked(item), let last = item.entry.lastMessage, last.timestamp > 0, !last.rowID.isEmpty,
              let api = try? appEnv.api() else { return }
        await api.messageMarkOwnRead(item.owner.rawValue, chat: item.entry.jid, id: last.rowID)
        // The peer's XEP-0333 marker in a 1:1, the XEP-0490 read point in a room.
        await api.messageMarkDisplayed(item.owner.rawValue, chat: item.entry.jid, id: last.rowID)
        ChatNotificationWithdrawal.withdraw(account: item.owner, chat: item.entry.bareJID)
    }

    /// "Mark as unread" (libtacky 1.2.5): a dot until the chat is read, here
    /// or on the account's other devices. A refusal leaves the row as it was.
    func markUnread(_ item: ChatListItem) async {
        try? await appEnv.api().chatlistMarkUnread(item.owner.rawValue, jid: item.entry.jid, on: true)
    }

    /// Close a chat (web's `chatActions.close`): hidden at once, kept out by
    /// `chatlist close` until a new message or a reopen (`ChatViewModel`).
    func close(_ item: ChatListItem) async {
        guard item.isClosable, let api = try? appEnv.api() else { return }
        hideClosed(item)
        await api.chatClose(item.owner.rawValue, jid: item.entry.jid)
    }

    /// Leave a group and hide its row (web's "Leave and close", GROUPCHATS-SPEC.md §3.2).
    func leaveRoom(_ item: ChatListItem) async {
        guard item.entry.isRoom, let peer = item.peer, let api = try? appEnv.api() else { return }
        hideClosed(item)
        let service = RoomService(api: api, account: item.owner.rawValue, room: peer.rawValue)
        let followed = (try? await api.mucsubSubscribed(item.owner.rawValue, jid: peer.rawValue)) ?? false
        await service.leave(unsubscribe: followed)
    }

    /// The invite an `invited` row holds is its newest message (§3.3); a row
    /// without one is joined through its bookmark.
    func acceptRoomInvite(_ item: ChatListItem) async {
        guard let peer = item.peer, let api = try? appEnv.api() else { return }
        if let last = item.entry.lastMessage, last.invite != nil {
            guard (try? await api.mucAcceptInvite(item.owner.rawValue, chat: item.entry.jid, id: last.rowID)) != nil else { return }
        } else {
            await api.bookmarksJoin(item.owner.rawValue, jid: peer.rawValue)
        }
        await RoomService(api: api, account: item.owner.rawValue, room: peer.rawValue).followAfterJoin(preferredNick: nil)
    }

    func declineRoomInvite(_ item: ChatListItem) async {
        guard let api = try? appEnv.api() else { return }
        if let last = item.entry.lastMessage, last.invite != nil {
            try? await api.mucDeclineInvite(item.owner.rawValue, chat: item.entry.jid, id: last.rowID)
        } else {
            await api.chatClose(item.owner.rawValue, jid: item.entry.jid)
        }
    }

    /// The row as closed, now, on the ordered path (an answer out meanwhile cannot undo it).
    func hideClosed(_ item: ChatListItem) {
        guard let current = allChats[item.owner]?[item.entry.jid]?.entry, !current.closed else { return }
        pendingChanges.append((item.owner, .item(ChatsListViewModel.closedRow(current))))
        flushChanges()
    }

    func setPinned(_ item: ChatListItem, pinned: Bool) async {
        guard let api = try? appEnv.api() else { return }
        if pinned {
            await api.chatPin(item.owner.rawValue, jid: item.entry.jid)
        } else {
            await api.chatUnpin(item.owner.rawValue, jid: item.entry.jid)
        }
        if item.entry.isRoom {
            await RoomPinMirror.shared.pin(api, acc: item.owner.rawValue, chat: item.entry.jid, pinned: pinned)
        }
    }
}

extension ChatsListViewModel {
    /// Which rows the list draws: every chat, rooms included, except one the
    /// user closed (`chatlist close`, as web's "Leave and close"); it comes
    /// back with its next message. The forward picker lists a conversation
    /// by the same rule. Applied when drawing only: the rows stay kept.
    nonisolated static func isListed(_ entry: ChatEntry, draft: String = "") -> Bool {
        RoomPresentation.isListed(entry, draft: draft)
    }

    /// The list's order of two rows (`sorted`), for a list of chats elsewhere
    /// (the forward picker's) to keep it.
    nonisolated static func precedes(_ lhs: ChatEntry, _ rhs: ChatEntry) -> Bool {
        let lhsPinned = lhs.pinned > 0
        let rhsPinned = rhs.pinned > 0
        if lhsPinned != rhsPinned { return lhsPinned }
        if lhsPinned, lhs.pinned != rhs.pinned { return lhs.pinned < rhs.pinned }
        if lhs.lastActivity != rhs.lastActivity { return lhs.lastActivity > rhs.lastActivity }
        return lhs.jid < rhs.jid
    }

    /// A `chatlist Item` over the row it replaces. A row the backend made
    /// while it could not read the chat's tail (no `last_message` and a
    /// `last_activity` of 0, as a store not yet open answers) keeps the
    /// tail and date the row had, so the chat neither drops out of the list
    /// nor jumps to its end. A cleared chat lost its tail first
    /// (`RowChange.cleared`), so its row is taken as it comes.
    nonisolated static func merged(_ entry: ChatEntry, over old: ChatEntry?) -> ChatEntry {
        guard let old, entry.lastMessage == nil, entry.lastActivity == 0,
              old.lastMessage != nil || old.lastActivity > 0
        else { return entry }
        var fields = entry.raw.objectValue
        fields["last_message"] = old.raw["last_message"]
        fields["last_activity"] = old.raw["last_activity"]
        return ChatEntry(.object(fields))
    }

    /// The row with its history gone from view: no tail, no date.
    nonisolated static func withoutTail(_ entry: ChatEntry) -> ChatEntry {
        var fields = entry.raw.objectValue
        fields["last_message"] = nil
        fields["last_activity"] = .number(0)
        return ChatEntry(.object(fields))
    }
}

// MARK: - Loading
private extension ChatsListViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events(where: ChatsListViewModel.wants)
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                self?.handle(event, runtime: runtime)
            }
            self?.eventsTask = nil
        }
    }

    /// Every enabled account's list. One account's failure leaves its rows
    /// as they were and the others still load (web's per-account `.catch`);
    /// its `connected` reseeds it.
    func loadAll(runtime: XMPPRuntime) async throws {
        let accounts = try await appEnv.accounts().filter(\.enabled)
        let owners = Set(accounts.map(\.bareJID))
        accountScopeGeneration &+= 1
        let generation = accountScopeGeneration
        enabledOwners = owners
        pruneOwners(keeping: owners)

        var failure: (any Error)?
        for account in accounts {
            guard !Task.isCancelled else { throw CancellationError() }
            let owner = account.bareJID
            if case .ready = await runtime.state(for: owner) {
                readyOwners.insert(owner)
            }
            let blockingChanged = await loadBlocking(for: owner, runtime: runtime)
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            var landed = false
            do {
                landed = try await loadChats(for: owner, runtime: runtime)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
            }
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            // A list that landed counted with the block list already.
            if blockingChanged, !landed {
                updateUnreadCount()
                applyFilter()
            }
        }
        if let failure { throw failure }
    }

    /// `chatlist get` for one account, as one step of the ordered path: the
    /// burst before it lands first, the answer replaces the account's rows,
    /// and every change that landed while it was out is laid again on top
    /// (it may be newer than the answer; one older is followed by the newer
    /// ones and ends the same). An answer older than one already landed is
    /// dropped, and so is one already landed (a read shared with another
    /// caller, `chatListRead`). A failure, or an empty answer for an account
    /// that has rows (a store not open yet, or reopening), leaves the rows
    /// as they were. Every full read feeds the mute mirror. True when the
    /// answer landed.
    @discardableResult
    func loadChats(for owner: BareJID, runtime: XMPPRuntime) async throws -> Bool {
        flushChanges()
        reloadTicket &+= 1
        let ticket = reloadTicket
        let start = reloadLogs[owner]?.count ?? 0
        reloadLogs[owner] = reloadLogs[owner] ?? []
        reloadsInFlight[owner, default: 0] += 1
        defer {
            reloadsInFlight[owner, default: 1] -= 1
            if reloadsInFlight[owner] == 0 {
                reloadsInFlight[owner] = nil
                reloadLogs[owner] = nil
            }
        }

        let answer: (read: Int, rows: [ChatEntry])
        do {
            answer = try await runtime.api.chatListRead(owner.rawValue)
        } catch {
            landedRead[owner] = nil
            throw error
        }
        let entries = answer.rows
        // What came while the answer was on its way lands now, and is logged.
        flushChanges()
        guard enabledOwners.contains(owner), ticket > landedTicket[owner, default: 0] else { return false }
        guard landedRead[owner]?.read != answer.read else { return false }
        if entries.isEmpty, !(allChats[owner] ?? [:]).isEmpty {
            landedRead[owner] = nil
            return false
        }
        landedTicket[owner] = ticket
        landedRead[owner] = (answer.read, ContinuousClock.now)

        // A row read again unchanged stays the reading the screen holds.
        let held = allChats[owner] ?? [:]
        var rows: [String: ChatListItem] = [:]
        for entry in entries where !entry.jid.isEmpty {
            if let old = held[entry.jid], old.entry == entry {
                rows[entry.jid] = old
            } else {
                rows[entry.jid] = ChatListItem(owner: owner, entry: entry)
            }
        }
        allChats[owner] = rows
        for change in (reloadLogs[owner] ?? []).dropFirst(start) {
            apply(change, for: owner)
        }
        appEnv.noteMutes(account: owner, entries: entries)
        updateUnreadCount()
        applyFilter()
        hasLoaded = true
        return true
    }

    /// The account's block list, kept; the caller recounts (a list read
    /// next counts with it). Read once per load: the backend fetches the
    /// server's list on every connect and says it in `blocking Changed`.
    /// True when it changed.
    func loadBlocking(for owner: BareJID, runtime: XMPPRuntime) async -> Bool {
        guard let list = try? await runtime.api.blockingList(owner.rawValue) else { return false }
        guard enabledOwners.contains(owner) else { return false }
        let blocked = Set(list.map { $0.lowercased() })
        guard blockedJIDs[owner] != blocked else { return false }
        blockedJIDs[owner] = blocked
        return true
    }

    /// Reload one account's list once, however often it is asked for meanwhile.
    func scheduleReload(for owner: BareJID, runtime: XMPPRuntime, delay: Duration = ChatsListViewModel.reloadDelay) {
        guard reloadTasks[owner] == nil else { return }
        let generation = accountScopeGeneration
        reloadTasks[owner] = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard let self, !Task.isCancelled else { return }
            reloadTasks[owner] = nil
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            do {
                try await loadChats(for: owner, runtime: runtime)
                loadError = nil
            } catch {
                guard generation == accountScopeGeneration else { return }
                loadError = XMPPError.from(error).message
            }
        }
    }
}

// MARK: - Events
extension ChatsListViewModel {
    /// The kinds `handle` acts on, picked on the runtime: a catch-up's
    /// presence, OMEMO and message traffic never wakes the list.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .settingChanged, .chatListItem, .chatListRemove, .chatListChanged, .messageCleared, .blockingChanged, .connectionState, .messageOwnRead:
            return true

        case .messageBlocked(_, let reason):
            return reason == "stranger"

        case .rosterChanged(let action, let jid):
            return action != "remove" && !jid.isEmpty

        case .accountRemoved, .accountDisabled:
            return true

        case .messageCatchupStarted(let jid), .messageCatchupDone(let jid, _):
            return jid.isEmpty

        default:
            return false
        }
    }

    /// How long a change waits before its burst lands: a frame after a
    /// quiet spell, and no sooner than `steadyGap` after the last timed
    /// burst while the changes keep coming (web's batch.ts `steadyTimer`).
    nonisolated static func flushWait(lastFlush: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Duration {
        guard let lastFlush else { return batchDelay }
        return max(batchDelay, lastFlush + steadyGap - now)
    }
}

private extension ChatsListViewModel {
    /// Never awaits: a backend read is a task of its own (`scheduleReload`),
    /// so the events behind this one are not held up by it.
    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) {
        // the workspaces are the installation's, no account's
        if case .settingChanged(let key, let value) = event.kind {
            if event.account == nil, key == ChatWorkspaceStore.setting {
                takeFolders(ChatWorkspaceStore.workspaces(value), active: activeWorkspaceID)
            }
            return
        }
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .chatListItem(let entry):
            enqueue(.item(entry), for: owner)

        case .messageBlocked(let from, let reason):
            guard reason == "stranger", let jid = try? BareJID(from) else { return }
            blockedStrangers.add(jid, account: owner)

        case .rosterChanged(let action, let jid):
            // added to the roster some other way: their notice is settled
            guard action != "remove", let jid = try? BareJID(jid) else { return }
            blockedStrangers.dismiss(jid, account: owner)

        case .accountRemoved, .accountDisabled:
            blockedStrangers.drop(owner)

        case .chatListRemove(let jid):
            enqueue(.remove(jid: jid), for: owner)

        case .chatListChanged:
            // What came before lands first; the list asked for then replaces it.
            flushChanges()
            scheduleReload(for: owner, runtime: runtime)

        case .messageCleared(let jid):
            // `chatlist Changed` follows a clear of ours; one from elsewhere
            // (OTR, a gateway) may come alone.
            enqueue(.cleared(jid: jid), for: owner)
            flushChanges()
            scheduleReload(for: owner, runtime: runtime)

        case .blockingChanged(let list):
            blockedJIDs[owner] = Set(list.map { $0.lowercased() })
            updateUnreadCount()
            applyFilter()

        case .connectionState(let state):
            switch state {
            case .ready:
                synchronizingOwners.remove(owner)
                updateSynchronizingState()
                // Only a session that came up is re-read (web's `#reseed`):
                // `conn pull State` says `connected` again for one that never
                // went down. A list read a moment ago (the launch's) is not
                // read again, and one still out is shared (`chatListRead`).
                // The block list comes as `blocking Changed` of itself.
                if readyOwners.insert(owner).inserted, !hasFreshList(owner) {
                    scheduleReload(for: owner, runtime: runtime, delay: .zero)
                }

            case .synchronizing:
                readyOwners.remove(owner)
                synchronizingOwners.insert(owner)
                updateSynchronizingState()

            default:
                readyOwners.remove(owner)
                synchronizingOwners.remove(owner)
                updateSynchronizingState()
            }

        case .messageCatchupStarted(let jid) where jid.isEmpty:
            synchronizingOwners.insert(owner)
            updateSynchronizingState()

        case .messageCatchupDone(let jid, _) where jid.isEmpty:
            // Each chat the catch-up touched re-emitted its row already.
            synchronizingOwners.remove(owner)
            updateSynchronizingState()

        case .messageOwnRead(let jid, _):
            // The read point moved (here or on another device): the delivered
            // notifications of that chat are withdrawn (by its thread,
            // `AppPushThread`) when the burst lands. A catch-up says this
            // for every chat it touched; one look at the delivered ones for
            // all of them, not one each.
            pendingReadThreads.insert(ChatNotificationWithdrawal.thread(account: owner, chat: ChatEntry.stripJoin(jid)))
            scheduleFlush()

        default:
            break
        }
    }

    /// Hold a change for the burst; the burst lands `flushWait` after its first change.
    func enqueue(_ change: RowChange, for owner: BareJID) {
        pendingChanges.append((owner, change))
        scheduleFlush()
    }

    /// Have the burst land `flushWait` from now, unless a run is set already.
    func scheduleFlush() {
        guard flushTask == nil else { return }
        let wait = ChatsListViewModel.flushWait(lastFlush: lastTimedFlush, now: .now)
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, !Task.isCancelled else { return }
            lastTimedFlush = .now
            flushChanges()
        }
    }

    /// Land the burst: every change in order, then one recount and one publish.
    func flushChanges() {
        flushTask?.cancel()
        flushTask = nil
        if !pendingReadThreads.isEmpty {
            let threads = pendingReadThreads
            pendingReadThreads = []
            withdrawNotifications(threads)
        }
        guard !pendingChanges.isEmpty else { return }
        let batch = pendingChanges
        pendingChanges = []
        var touched: Set<BareJID> = []
        for (owner, change) in batch where enabledOwners.contains(owner) {
            apply(change, for: owner)
            if reloadsInFlight[owner, default: 0] > 0 {
                reloadLogs[owner, default: []].append(change)
            }
            touched.insert(owner)
        }
        guard !touched.isEmpty else { return }
        updateUnreadCount()
        applyFilter()
        hasLoaded = true
    }

    /// One change to the account's rows. A row is only ever dropped by a
    /// `chatlist Remove`, never because it is not listed for now.
    func apply(_ change: RowChange, for owner: BareJID) {
        switch change {
        case .item(let entry):
            guard !entry.jid.isEmpty else { return }
            let old = allChats[owner]?[entry.jid]?.entry
            allChats[owner, default: [:]][entry.jid] = ChatListItem(owner: owner, entry: ChatsListViewModel.merged(entry, over: old))

        case .remove(let jid):
            allChats[owner]?.removeValue(forKey: jid)

        case .cleared(let jid):
            let bare = ChatEntry.stripJoin(jid)
            for (key, item) in allChats[owner] ?? [:] where bare.isEmpty || item.entry.bareJID == bare {
                allChats[owner]?[key] = ChatListItem(owner: owner, entry: ChatsListViewModel.withoutTail(item.entry))
            }
        }
    }
}

// MARK: - Derived state
private extension ChatsListViewModel {
    func pruneOwners(keeping owners: Set<BareJID>) {
        allChats = allChats.filter { owners.contains($0.key) }
        blockedJIDs = blockedJIDs.filter { owners.contains($0.key) }
        landedTicket = landedTicket.filter { owners.contains($0.key) }
        landedRead = landedRead.filter { owners.contains($0.key) }
        readyOwners.formIntersection(owners)
        synchronizingOwners.formIntersection(owners)
        for (owner, task) in reloadTasks where !owners.contains(owner) {
            task.cancel()
            reloadTasks[owner] = nil
        }
        updateSynchronizingState()
        updateUnreadCount()
        applyFilter()
    }

    /// The tab's badge (anotherim-js's unread.ts): the unread messages of
    /// the listed, unblocked chats, leaving out a chat while it is muted (the
    /// expiry applied) -- mentions in it included, since a muted chat is
    /// quiet whatever it holds. The folder chips count differently on
    /// purpose (`alertsUnread`: chats, a muted one for a mention).
    func updateUnreadCount() {
        let now = Date()
        var total: UInt64 = 0
        var byThread: [String: Int] = [:]
        // the mac's menu bar dot, anotherim-js's tray rule: a muted chat counts by its mentions
        var menuBarUnread = false
        var soonest: Date?
        for (owner, rows) in allChats {
            for entry in rows.values.lazy.map(\.entry) where entry.muted {
                if let end = ChatsListViewModel.timedMuteEnd(entry, after: now), soonest.map({ end < $0 }) ?? true {
                    soonest = end
                }
            }
            for entry in rows.values.lazy.map(\.entry)
            where entry.unread > 0 && ChatsListViewModel.isListed(entry) && !isBlocked(entry.bareJID, owner: owner) {
                if entry.isMuted(at: now) {
                    menuBarUnread = menuBarUnread || entry.unreadMentions > 0
                    continue
                }
                menuBarUnread = true
                let (value, overflow) = total.addingReportingOverflow(UInt64(entry.unread))
                total = overflow ? UInt64.max : value
                byThread[ChatNotificationWithdrawal.thread(account: owner, chat: entry.bareJID), default: 0] += entry.unread
            }
        }
        if totalUnreadCount != total {
            totalUnreadCount = total
        }
        if unreadByThread != byThread {
            unreadByThread = byThread
            // the app icon and the app group's copy a push counts on from
            if hasLoaded { appEnv.showUnread(byThread) }
        }
        appEnv.menuBar.setUnread(menuBarUnread)
        scheduleMuteExpiry(soonest)
    }

    /// When a row's timed mute ends, if it is still to come.
    nonisolated static func timedMuteEnd(_ entry: ChatEntry, after now: Date) -> Date? {
        guard !entry.mutedUntil.isEmpty, entry.mutedUntil != "never",
              let end = dateFromWireStamp(.string(entry.mutedUntil)), end > now else { return nil }
        return end
    }

    /// Recount and redraw just after the soonest timed mute ends.
    func scheduleMuteExpiry(_ end: Date?) {
        guard end != muteExpiry else { return }
        muteExpiry = end
        muteExpiryTask?.cancel()
        muteExpiryTask = nil
        guard let end else { return }
        let wait = Duration.milliseconds(Int64(max(0, end.timeIntervalSinceNow) * 1000) + 50)
        muteExpiryTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, !Task.isCancelled else { return }
            muteExpiry = nil
            updateUnreadCount()
            applyFilter()
        }
    }

    func updateSynchronizingState() {
        let value = !synchronizingOwners.isEmpty
        if isSynchronizing != value {
            isSynchronizing = value
        }
    }

    /// Pinned rows first, by their place (`pinned` is 1-based from the top,
    /// as every other client draws it), then by the last activity, newest first.
    internal static func sorted(_ items: [ChatListItem]) -> [ChatListItem] {
        items.sorted { precedes($0.entry, $1.entry) }
    }

    /// The rows drawn: listed, not blocked, in the workspace and its tab, matching the search;
    /// published only when they changed.
    func applyFilter() {
        neighborLines.removeAll()
        let view = ChatListView(listInput(folder: activeFolderID, search: searchString))
        if folders != view.folders {
            folders = view.folders
        }
        if searchString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, activeFolderID != view.shownFolder {
            activeFolderID = view.shownFolder
        }
        if folderUnreadCounts != view.folderCounts {
            folderUnreadCounts = view.folderCounts
        }
        if workspaceUnreadCounts != view.workspaceCounts {
            workspaceUnreadCounts = view.workspaceCounts
        }
        if chats != view.chats {
            chats = view.chats
            // a room with channels knows its channels' rows from the list's
            for (owner, items) in view.chats {
                appEnv.muc2.setRows(items.map(\.entry), owner: owner)
            }
            rebuildLines()
        }
    }

    private func listInput(folder: String, search: String) -> ChatListView.Input {
        ChatListView.Input(
            rows: allChats, search: search, folder: folder, workspaces: workspaces,
            workspace: activeWorkspaceID, now: Date(),
            isBlocked: { self.isBlocked($0, owner: $1) }, draftWords: { self.draftWords($0) }
        )
    }

    /// Whether the account's list landed from a full read within `reseedFreshness`.
    func hasFreshList(_ owner: BareJID) -> Bool {
        guard let landed = landedRead[owner] else { return false }
        return ContinuousClock.now - landed.at < ChatsListViewModel.reseedFreshness
    }

    func isBlocked(_ jid: String, owner: BareJID) -> Bool {
        jid.lowercased() != owner.rawValue && blockedJIDs[owner, default: []].contains(jid.lowercased())
    }
}

// MARK: - Folders

extension ChatsListViewModel {
    /// another tab inside the workspace: this window's alone
    func selectFolder(_ id: String) {
        guard id != activeFolderID, folders.contains(where: { $0.id == id }) else { return }
        activeFolderID = id
        applyFilter()
    }

    /// another workspace: at once here, and kept as this device's choice
    func selectWorkspace(_ id: String) {
        guard id != activeWorkspaceID, workspaces.contains(where: { $0.id == id }) else { return }
        activeWorkspaceID = id
        activeFolderID = ChatListFolder.allID
        applyFilter()
        guard let api = try? appEnv.api() else { return }
        Task { await api.settingSet(ChatWorkspaceStore.activeSetting, value: id) }
    }

    /// every contact group any chat is in, for the workspace editor
    var allRosterGroups: [String] {
        let names = allChats.values.flatMap(\.values).flatMap { $0.entry.raw["groups"].stringArray }
        return Set(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// the editor's model for a new workspace (nil) or one to change
    func workspaceEditor(for workspace: ChatWorkspace?) -> ChatWorkspaceEditorModel {
        ChatWorkspaceEditorModel(
            workspace: workspace,
            rosterGroups: allRosterGroups,
            accounts: enabledOwners.map(\.rawValue).sorted(),
            api: { [appEnv] in try appEnv.api() }
        )
    }

    /// the workspaces as this device keeps them
    func loadFolders() async {
        let keys = [ChatWorkspaceStore.setting, ChatWorkspaceStore.activeSetting]
        guard let api = try? appEnv.api(), let kept = try? await api.settingGetMany(keys) else { return }
        let active = kept[ChatWorkspaceStore.activeSetting] ?? ""
        takeFolders(ChatWorkspaceStore.workspaces(kept[ChatWorkspaceStore.setting] ?? ""), active: active.isEmpty ? activeWorkspaceID : active)
    }

    /// the workspaces and the active one, as read or as the setting's change tells them; with the active
    /// one gone the list falls back to everything
    func takeFolders(_ kept: [ChatWorkspace], active: String) {
        let list = [ChatWorkspace.everything] + kept
        if workspaces != list {
            workspaces = list
        }
        // the tab libtacky's tags module kept as the active one
        if active == ChatListFolder.unreadID || active == ChatListFolder.groupsID {
            activeFolderID = active
        }
        let id = list.contains { $0.id == active } ? active : ChatWorkspace.everythingID
        if activeWorkspaceID != id {
            activeWorkspaceID = id
            activeFolderID = ChatListFolder.allID
        }
        applyFilter()
    }

    /// The name and address of the chat a found message sits in, as its row would draw them.
    func chat(of hit: ChatListMessageHit) -> (entry: ChatEntry?, name: String) {
        let rows = allChats[hit.owner] ?? [:]
        if let item = rows[hit.chatJID] ?? rows[RoomAddress.chat(ChatEntry.stripJoin(hit.chatJID))] {
            return (item.entry, item.displayName)
        }
        let bare = ChatEntry.stripJoin(hit.chatJID)
        return (nil, (try? BareJID(bare))?.localpart ?? bare)
    }
}

// MARK: - Message search

private extension ChatsListViewModel {
    /// The words typed, a pause later, looked for in every account's stored
    /// messages; a query of one letter finds too much to be worth a row.
    func scheduleMessageSearch() {
        messageSearchTask?.cancel()
        let query = searchString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= ChatListMessageHit.minimumQuery else {
            if !messageHits.isEmpty {
                messageHits = []
            }
            return
        }
        messageSearchTask = Task { [weak self] in
            try? await Task.sleep(for: ChatListMessageHit.typingPause)
            guard !Task.isCancelled else { return }
            await self?.searchMessages(query)
        }
    }

    func searchMessages(_ query: String) async {
        guard let api = try? appEnv.api() else { return }
        var hits: [ChatListMessageHit] = []
        for owner in enabledOwners.sorted() {
            // One account's failure leaves its messages unfound, nothing worse.
            guard let page = try? await api.messageSearch(
                owner.rawValue, chat: nil, query: query, limit: ChatListMessageHit.pageSize, tag: "chatlist/search"
            ) else { continue }
            guard !Task.isCancelled else { return }
            // A room's private chat (`room@host/nick`, the one chat JID with a
            // resource) has no screen a bare JID opens, so it is not offered.
            for (message, jid) in zip(page.messages, page.chatJIDs)
            where !jid.isEmpty && !ChatEntry.stripJoin(jid).contains("/") && !isBlocked(ChatEntry.stripJoin(jid), owner: owner) {
                hits.append(ChatListMessageHit(owner: owner, chatJID: jid, message: message))
            }
        }
        guard !Task.isCancelled, searchString.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
        hits.sort { $0.message.timestamp > $1.message.timestamp }
        if messageHits != hits {
            messageHits = hits
        }
    }
}

// MARK: - Notification withdrawal

/// The push extension files a chat's notices under the chat's thread
/// identifier (`AppPushThread`); when the chat's read point moves, those
/// are taken off the lock screen here (C12: "notifications for a chat are
/// withdrawn when its read point moves"). By the thread, never by the
/// notification's identifier, which iOS sets (a random id, or the push's
/// `apns-collapse-id`) and which names no chat.
enum ChatNotificationWithdrawal {
    static func thread(account: BareJID, chat: String) -> String {
        AppPushThread.identifier(account: account.rawValue, chat: chat)
    }

    /// The identifiers of the delivered notices in `thread`.
    static func identifiers(in thread: String, of delivered: [(identifier: String, thread: String)]) -> [String] {
        identifiers(in: [thread], of: delivered)
    }

    /// The identifiers of the delivered notices in any of `threads`.
    static func identifiers(in threads: Set<String>, of delivered: [(identifier: String, thread: String)]) -> [String] {
        delivered.filter { threads.contains($0.thread) }.map(\.identifier)
    }

    @MainActor
    static func withdraw(account: BareJID, chat: String) {
        withdraw(threads: [Self.thread(account: account, chat: chat)])
    }

    /// How long a thread looked up stays clear: a chat read message by message asks the
    /// notification centre once in that time, not at every message. A return to the app forgets it.
    static let quiet: TimeInterval = 30
    @MainActor private static var cleared: [String: Date] = [:]

    /// The threads worth a lookup now, those cleared lately left out; they count as cleared from `now`.
    @MainActor
    static func due(_ threads: Set<String>, at now: Date = Date()) -> Set<String> {
        let due = threads.filter { cleared[$0].map { now.timeIntervalSince($0) >= quiet } ?? true }
        for thread in due { cleared[thread] = now }
        return due
    }

    /// The app came back: notices may have been delivered while it was away.
    @MainActor
    static func forget() {
        cleared.removeAll()
    }

    /// The delivered notices in any of `threads`, looked up once for them all.
    @MainActor
    static func withdraw(threads: Set<String>) {
        let threads = due(threads)
        guard !threads.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let withdrawn = Self.identifiers(
                in: threads,
                of: delivered.map { (identifier: $0.request.identifier, thread: $0.request.content.threadIdentifier) }
            )
            guard !withdrawn.isEmpty else { return }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: withdrawn)
        }
    }
}

extension ChatsListViewModel {
    /// The rows drawn for an account with a room's channels as one row (`Muc2ListItem`): its newest
    /// message from any channel, the unread of the channels not muted (anotherim-js chat-list rows).
    func listItems(_ items: [ChatListItem], owner: BareJID) -> [Muc2ListItem] {
        Muc2Rules.group(items, owner: owner, source: appEnv.muc2.groupingSource(owner))
    }

    func rebuildLines() {
        if muc2Watch == nil {
            muc2Watch = appEnv.muc2.$revision.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.rebuildLines() }
        }
        neighborLines.removeAll()
        let next = makeLines(of: chats)
        if next != lines { lines = next }
    }

    /// another tab's lines by the same rules as the shown one's, for the swipe to draw beside it; worked out
    /// once per tab until the rows change, not on each frame of the swipe
    func linesShown(in folder: String) -> [ChatListLine] {
        if let kept = neighborLines[folder] { return kept }
        let shown = makeLines(of: ChatListView(listInput(folder: folder, search: "")).chats)
        neighborLines[folder] = shown
        return shown
    }

    private func makeLines(of chats: [BareJID: [ChatListItem]]) -> [ChatListLine] {
        let owners = chats.keys.sorted()
        var next: [ChatListLine] = []
        for owner in owners {
            if owners.count > 1 {
                next.append(.account(owner))
            }
            let strangers = blockedStrangers.rows(owner)
            let expanded = strangersExpanded.contains(owner)
            next += strangers.prefix(expanded ? strangers.count : BlockedStrangers.shown).map { ChatListLine.stranger(owner, $0.jid) }
            if strangers.count > BlockedStrangers.shown {
                next.append(.strangersMore(owner))
            }
            next += listItems(chats[owner] ?? [], owner: owner).map { item in
                switch item {
                case .row(let chat): ChatListLine.chat(chat)
                case .head(let head): ChatListLine.room(head)
                }
            }
        }
        return next
    }
}
