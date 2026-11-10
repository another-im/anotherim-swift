// The view model's extensions read its private state; splitting them over files
// would make that state module-internal for the sake of a line count.
// swiftlint:disable file_length

import Foundation
import SwiftUI
@preconcurrency import UserNotifications

/// One row of the chat list: an account's `ChatEntry` with the JIDs the
/// screens address it by.
struct ChatListItem: Identifiable, Equatable, Sendable {
    let owner: BareJID
    let entry: ChatEntry

    var id: String {
        "\(owner.rawValue)|\(entry.jid)"
    }

    /// The bare JID the chat is with (a room's `?join` taken off).
    var peer: BareJID? {
        try? BareJID(chat: entry.jid)
    }

    var isSelfChat: Bool {
        entry.selfChat || entry.bareJID == owner.rawValue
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
    @Published private(set) var hasLoaded = false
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
    /// The folders over the list (`tags list`, Telegram's folders): the
    /// three built-in ones, then the user's own, synced across devices.
    @Published private(set) var folders: [ChatListFolder] = ChatListFolder.builtIn
    /// The folder drawn, this device's (`tags active`); a search ignores it.
    @Published private(set) var activeFolderID = ChatListFolder.allID
    /// Per folder, how many of its chats have something unread that alerts.
    @Published private(set) var folderUnreadCounts: [String: Int] = [:]
    /// Messages the search found (`message search`, local), newest first.
    @Published private(set) var messageHits: [ChatListMessageHit] = []

    /// How long a burst of rows gathers before it lands (web's batch.ts).
    nonisolated static let batchDelay: Duration = .milliseconds(80)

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
    private var allChats: [BareJID: [String: ChatEntry]] = [:]
    private var blockedJIDs: [BareJID: Set<String>] = [:]
    /// Names resolved outside the row (`nick get`, `vcard`), per account and chat.
    private var resolvedNames: [BareJID: [String: String]] = [:]
    private var nameLookupRequested: [BareJID: Set<String>] = [:]
    private var vcardFetchRequested: [BareJID: Set<String>] = [:]
    /// Rooms asked `muc room_info` this session, answered or not (or still out).
    private var roomInfoRequested: [BareJID: Set<String>] = [:]
    private var nameTasks: [BareJID: Task<Void, Never>] = [:]
    private var namesAgain: Set<BareJID> = []
    private var enabledOwners: Set<BareJID> = []
    private var readyOwners: Set<BareJID> = []
    private var synchronizingOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?
    private var reloadTasks: [BareJID: Task<Void, Never>] = [:]
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0
    /// The burst gathering, oldest first, and the run that lands it.
    private var pendingChanges: [(owner: BareJID, change: RowChange)] = []
    private var flushTask: Task<Void, Never>?
    /// The changes that landed while a `chatlist get` of the account was out:
    /// laid again over its answer (`loadChats`).
    private var reloadLogs: [BareJID: [RowChange]] = [:]
    private var reloadsInFlight: [BareJID: Int] = [:]
    private var reloadTicket: UInt64 = 0
    private var landedTicket: [BareJID: UInt64] = [:]
    /// What a custom folder shows, as `tags match` answered (`ChatListItem.id`s);
    /// only the active one is asked, after every burst while it is up.
    private var folderMatches: [String: Set<String>] = [:]
    /// Each custom folder's filter as last taken, so a `tags Changed` that
    /// only moved the active folder (our own `tags select` coming back)
    /// keeps the matches it did not change.
    private var folderFilters: [String: TackyTypes.TagFilter] = [:]
    private var folderMatchTask: Task<Void, Never>?
    private var messageSearchTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
        flushTask?.cancel()
        folderMatchTask?.cancel()
        messageSearchTask?.cancel()
        for task in reloadTasks.values {
            task.cancel()
        }
        for task in nameTasks.values {
            task.cancel()
        }
    }

    var hasVisibleRows: Bool {
        chats.values.contains { !$0.isEmpty }
    }

    var hasAnyChats: Bool {
        allChats.contains { owner, rows in
            rows.values.contains { ChatsListViewModel.isListed($0) && !isBlocked($0.bareJID, owner: owner) }
        }
    }

    /// The row's name: the backend's, else a resolved one (a room's own name, a nick or a vCard name), else the localpart.
    func displayName(for item: ChatListItem) -> String {
        if item.isSelfChat {
            return String(localized: .chatsListSelfNotes)
        }
        let name = item.entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            return name
        }
        if let resolved = resolvedNames[item.owner]?[item.entry.bareJID] {
            return resolved
        }
        return item.peer?.localpart ?? item.entry.bareJID
    }

    func isBlocked(_ item: ChatListItem) -> Bool {
        isBlocked(item.entry.bareJID, owner: item.owner)
    }

    /// A screen that opens a chat with only a JID: the row, when the list has it.
    func entry(owner: BareJID, jid: String) -> ChatEntry? {
        allChats[owner]?[jid]
    }

    // MARK: - Lifecycle

    func activate() async {
        await refresh()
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
        flushChanges()
        for task in reloadTasks.values {
            task.cancel()
        }
        reloadTasks.removeAll()
        for task in nameTasks.values {
            task.cancel()
        }
        nameTasks.removeAll()
        namesAgain.removeAll()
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
        // A message's stamp only (as web): `mark_displayed` finds no row at
        // a bare activity stamp and would send nothing. A mark goes with the
        // read (libtacky takes it away on `mark_own_read`).
        guard item.entry.unread > 0, !isBlocked(item), let timestamp = item.entry.lastMessage?.timestamp, timestamp > 0,
              let api = try? appEnv.api() else { return }
        await api.messageMarkOwnRead(item.owner.rawValue, chat: item.entry.jid, timestamp: timestamp)
        // The peer's XEP-0333 marker in a 1:1, the XEP-0490 read point in a room.
        await api.messageMarkDisplayed(item.owner.rawValue, chat: item.entry.jid, timestamp: timestamp)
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
            guard (try? await api.mucAcceptInvite(item.owner.rawValue, chat: item.entry.jid, timestamp: last.timestamp)) != nil else { return }
        } else {
            await api.bookmarksJoin(item.owner.rawValue, jid: peer.rawValue)
        }
        await RoomService(api: api, account: item.owner.rawValue, room: peer.rawValue).followAfterJoin(preferredNick: nil)
    }

    func declineRoomInvite(_ item: ChatListItem) async {
        guard let api = try? appEnv.api() else { return }
        if let last = item.entry.lastMessage, last.invite != nil {
            try? await api.mucDeclineInvite(item.owner.rawValue, chat: item.entry.jid, timestamp: last.timestamp)
        } else {
            await api.chatClose(item.owner.rawValue, jid: item.entry.jid)
        }
    }

    /// The row as closed, now, on the ordered path (an answer out meanwhile cannot undo it).
    func hideClosed(_ item: ChatListItem) {
        guard let current = allChats[item.owner]?[item.entry.jid], !current.closed else { return }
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
    /// back with its next message. The chat screen's forward picker applies
    /// the same rule. Applied when drawing only: the rows stay kept.
    nonisolated static func isListed(_ entry: ChatEntry) -> Bool {
        RoomPresentation.isListed(entry)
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
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event, runtime: runtime)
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
            await loadBlocking(for: owner, runtime: runtime)
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            do {
                try await loadChats(for: owner, runtime: runtime)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
            }
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            resolveNamesSoon(for: owner, runtime: runtime)
        }
        if let failure { throw failure }
    }

    /// `chatlist get` for one account, as one step of the ordered path: the
    /// burst before it lands first, the answer replaces the account's rows,
    /// and every change that landed while it was out is laid again on top
    /// (it may be newer than the answer; one older is followed by the newer
    /// ones and ends the same). An answer older than one already landed is
    /// dropped. A failure, or an empty answer for an account that has rows
    /// (a store not open yet, or reopening), leaves the rows as they were.
    /// Every full read feeds the mute mirror.
    func loadChats(for owner: BareJID, runtime: XMPPRuntime) async throws {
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

        let entries = try await runtime.api.chatList(owner.rawValue)
        // What came while the answer was on its way lands now, and is logged.
        flushChanges()
        guard enabledOwners.contains(owner), ticket > landedTicket[owner, default: 0] else { return }
        if entries.isEmpty, !(allChats[owner] ?? [:]).isEmpty { return }
        landedTicket[owner] = ticket

        var rows: [String: ChatEntry] = [:]
        for entry in entries where !entry.jid.isEmpty {
            rows[entry.jid] = entry
        }
        allChats[owner] = rows
        for change in (reloadLogs[owner] ?? []).dropFirst(start) {
            apply(change, for: owner)
        }
        appEnv.noteMutes(account: owner, entries: entries)
        pruneNames(for: owner)
        updateUnreadCount()
        applyFilter()
        hasLoaded = true
        scheduleFolderMatch()
    }

    func loadBlocking(for owner: BareJID, runtime: XMPPRuntime) async {
        guard let list = try? await runtime.api.blockingList(owner.rawValue) else { return }
        guard enabledOwners.contains(owner) else { return }
        blockedJIDs[owner] = Set(list.map { $0.lowercased() })
        updateUnreadCount()
        applyFilter()
    }

    /// Reload one account's list once, however often it is asked for meanwhile.
    func scheduleReload(for owner: BareJID, runtime: XMPPRuntime, delay: Duration = .zero) {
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
                resolveNamesSoon(for: owner, runtime: runtime)
                loadError = nil
            } catch {
                guard generation == accountScopeGeneration else { return }
                loadError = XMPPError.from(error).message
            }
        }
    }

    // MARK: - Names

    /// One run of `resolveNames` per account at a time, again once it is
    /// done when rows came meanwhile; never on the event path.
    func resolveNamesSoon(for owner: BareJID, runtime: XMPPRuntime) {
        guard nameTasks[owner] == nil else {
            namesAgain.insert(owner)
            return
        }
        let generation = accountScopeGeneration
        nameTasks[owner] = Task { [weak self] in
            await self?.resolveNames(for: owner, runtime: runtime, generation: generation)
            // A cancelled run was taken off `nameTasks` by whoever cancelled
            // it (`stop`, `pruneOwners`), and a newer run may hold its place.
            guard let self, !Task.isCancelled else { return }
            nameTasks[owner] = nil
            if namesAgain.remove(owner) != nil {
                resolveNamesSoon(for: owner, runtime: runtime)
            }
        }
    }

    /// For rows the backend gave no name: a room's `muc room_info`; else `nick get`, then one `vcard fetch`
    /// per chat per session while the account is online. (`vcard get` is the
    /// account's own card, never a contact's.)
    func resolveNames(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let rows = (allChats[owner] ?? [:]).values.filter {
            $0.name.isEmpty && !$0.selfChat && $0.bareJID != owner.rawValue && ChatsListViewModel.isListed($0)
        }
        var resolved = false
        for entry in rows {
            guard !Task.isCancelled, generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            let jid = entry.bareJID
            guard resolvedNames[owner]?[jid] == nil else { continue }

            // A room its bookmark does not name: the name it gives itself, as
            // its header shows (`muc room_info`, local). Asked once per
            // session, answered or not; a join or a new session asks again.
            if entry.isRoom {
                guard roomInfoRequested[owner, default: []].insert(jid).inserted else { continue }
                if let info = try? await runtime.api.mucRoomInfo(owner.rawValue, jid: jid), info.fetched,
                   let value = normalized(info.name)
                {
                    resolvedNames[owner, default: [:]][jid] = value
                    resolved = true
                }
                continue
            }

            // The local answers, once per chat and session.
            if nameLookupRequested[owner, default: []].insert(jid).inserted {
                if let nick = try? await runtime.api.nickGet(owner.rawValue, jid: jid), let value = normalized(nick) {
                    resolvedNames[owner, default: [:]][jid] = value
                    resolved = true
                    continue
                }
            }
            // The network answer, once per chat and session, only while online.
            guard readyOwners.contains(owner), vcardFetchRequested[owner, default: []].insert(jid).inserted else { continue }
            if let card = try? await runtime.api.vcardFetch(owner.rawValue, jid: jid),
               let value = normalized(card.fullName) ?? normalized(card.nickname)
            {
                resolvedNames[owner, default: [:]][jid] = value
                resolved = true
            }
        }
        guard resolved, generation == accountScopeGeneration else { return }
        applyFilter(namesChanged: true)
    }

    func refreshName(for owner: BareJID, jid: String, runtime: XMPPRuntime) async {
        guard enabledOwners.contains(owner) else { return }
        if let nick = try? await runtime.api.nickGet(owner.rawValue, jid: jid), let value = normalized(nick) {
            resolvedNames[owner, default: [:]][jid] = value
        } else {
            resolvedNames[owner]?[jid] = nil
        }
        applyFilter(namesChanged: true)
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Events
private extension ChatsListViewModel {
    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        // The folders are the installation's, no account's.
        if case .tagsChanged(let changed) = event.kind {
            takeFolders(changed.tags, active: changed.active, filtersChanged: true)
            return
        }
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .chatListItem(let entry):
            enqueue(.item(entry), for: owner, runtime: runtime)

        case .chatListRemove(let jid):
            enqueue(.remove(jid: jid), for: owner, runtime: runtime)

        case .chatListChanged:
            // What came before lands first; the list asked for then replaces it.
            flushChanges()
            scheduleReload(for: owner, runtime: runtime)

        case .messageCleared(let jid):
            // `chatlist Changed` follows a clear of ours; one from elsewhere
            // (OTR, a gateway) may come alone.
            enqueue(.cleared(jid: jid), for: owner, runtime: runtime)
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
                // `conn pull State` says `connected` again for one that never went down.
                if readyOwners.insert(owner).inserted {
                    roomInfoRequested[owner] = nil
                    scheduleReload(for: owner, runtime: runtime)
                    await loadBlocking(for: owner, runtime: runtime)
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

        case .nickChanged(let jid):
            await refreshName(for: owner, jid: ChatEntry.stripJoin(jid), runtime: runtime)

        case .vcardUpdate:
            // Whose card changed is not said: the rows without a name are asked again.
            for jid in (resolvedNames[owner] ?? [:]).keys {
                await refreshName(for: owner, jid: jid, runtime: runtime)
            }

        case .messageOwnRead(let jid, _):
            // The read point moved (here or on another device): the delivered
            // notifications of that chat are withdrawn (by its thread, `AppPushThread`).
            ChatNotificationWithdrawal.withdraw(account: owner, chat: ChatEntry.stripJoin(jid))

        default:
            break
        }
    }

    /// Hold a change for the burst; the burst lands `batchDelay` after its first change.
    func enqueue(_ change: RowChange, for owner: BareJID, runtime: XMPPRuntime) {
        pendingChanges.append((owner, change))
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: ChatsListViewModel.batchDelay)
            guard let self, !Task.isCancelled else { return }
            flushChanges(runtime: runtime)
        }
    }

    /// Land the burst: every change in order, then one recount and one
    /// publish, and the names of the rows that came without one.
    func flushChanges(runtime: XMPPRuntime? = nil) {
        flushTask?.cancel()
        flushTask = nil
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
        scheduleFolderMatch()
        guard let runtime = runtime ?? (try? appEnv.xmppRuntime()) else { return }
        for owner in touched where needsNames(owner) {
            resolveNamesSoon(for: owner, runtime: runtime)
        }
    }

    /// One change to the account's rows. A row is only ever dropped by a
    /// `chatlist Remove`, never because it is not listed for now.
    func apply(_ change: RowChange, for owner: BareJID) {
        switch change {
        case .item(let entry):
            guard !entry.jid.isEmpty else { return }
            let old = allChats[owner]?[entry.jid]
            if entry.isRoom, let old, old.roomState != entry.roomState {
                // Joined (or left) since it was asked: its own name may be known now.
                roomInfoRequested[owner]?.remove(entry.bareJID)
            }
            allChats[owner, default: [:]][entry.jid] = ChatsListViewModel.merged(entry, over: old)

        case .remove(let jid):
            guard allChats[owner]?.removeValue(forKey: jid) != nil else { return }
            resolvedNames[owner]?[ChatEntry.stripJoin(jid)] = nil

        case .cleared(let jid):
            let bare = ChatEntry.stripJoin(jid)
            for (key, entry) in allChats[owner] ?? [:] where bare.isEmpty || entry.bareJID == bare {
                allChats[owner]?[key] = ChatsListViewModel.withoutTail(entry)
            }
        }
    }

    /// Whether a listed row has no name yet and was not asked for one this session.
    func needsNames(_ owner: BareJID) -> Bool {
        let rooms = roomInfoRequested[owner] ?? []
        let others = nameLookupRequested[owner] ?? []
        let names = resolvedNames[owner] ?? [:]
        return (allChats[owner] ?? [:]).values.contains { entry in
            guard entry.name.isEmpty, !entry.selfChat, entry.bareJID != owner.rawValue, names[entry.bareJID] == nil,
                  ChatsListViewModel.isListed(entry)
            else { return false }
            return !(entry.isRoom ? rooms : others).contains(entry.bareJID)
        }
    }
}

// MARK: - Derived state
private extension ChatsListViewModel {
    func pruneNames(for owner: BareJID) {
        let current = Set((allChats[owner] ?? [:]).values.map(\.bareJID))
        resolvedNames[owner] = resolvedNames[owner, default: [:]].filter { current.contains($0.key) }
    }

    func pruneOwners(keeping owners: Set<BareJID>) {
        allChats = allChats.filter { owners.contains($0.key) }
        resolvedNames = resolvedNames.filter { owners.contains($0.key) }
        nameLookupRequested = nameLookupRequested.filter { owners.contains($0.key) }
        vcardFetchRequested = vcardFetchRequested.filter { owners.contains($0.key) }
        roomInfoRequested = roomInfoRequested.filter { owners.contains($0.key) }
        blockedJIDs = blockedJIDs.filter { owners.contains($0.key) }
        landedTicket = landedTicket.filter { owners.contains($0.key) }
        readyOwners.formIntersection(owners)
        synchronizingOwners.formIntersection(owners)
        for (owner, task) in reloadTasks where !owners.contains(owner) {
            task.cancel()
            reloadTasks[owner] = nil
        }
        for (owner, task) in nameTasks where !owners.contains(owner) {
            task.cancel()
            nameTasks[owner] = nil
        }
        updateSynchronizingState()
        updateUnreadCount()
        applyFilter()
    }

    func updateUnreadCount() {
        var total: UInt64 = 0
        for (owner, rows) in allChats {
            for entry in rows.values where entry.unread > 0 && ChatsListViewModel.isListed(entry) && !isBlocked(entry.bareJID, owner: owner) {
                let (value, overflow) = total.addingReportingOverflow(UInt64(entry.unread))
                total = overflow ? UInt64.max : value
            }
        }
        if totalUnreadCount != total {
            totalUnreadCount = total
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
        items.sorted { lhs, rhs in
            let lhsPinned = lhs.entry.pinned > 0
            let rhsPinned = rhs.entry.pinned > 0
            if lhsPinned != rhsPinned { return lhsPinned }
            if lhsPinned, lhs.entry.pinned != rhs.entry.pinned { return lhs.entry.pinned < rhs.entry.pinned }
            if lhs.entry.lastActivity != rhs.entry.lastActivity { return lhs.entry.lastActivity > rhs.entry.lastActivity }
            return lhs.entry.jid < rhs.entry.jid
        }
    }

    /// The rows drawn: listed, not blocked, matching the search; published
    /// only when they changed, or when a name the rows draw did.
    func applyFilter(namesChanged: Bool = false) {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        // A search looks through every chat; otherwise the active folder decides.
        let folder = query.isEmpty ? activeFolderID : ChatListFolder.allID
        let folderMatch = folderMatches[folder]
        var counts: [String: Int] = [:]
        var result: [BareJID: [ChatListItem]] = [:]
        for (owner, rows) in allChats {
            let items = rows.values
                .filter { ChatsListViewModel.isShown($0, searching: !query.isEmpty) && !isBlocked($0.bareJID, owner: owner) }
                .map { ChatListItem(owner: owner, entry: $0) }
            for item in items where ChatsListViewModel.alertsUnread(item.entry) {
                for candidate in folders where ChatsListViewModel.folder(candidate.id, shows: item, matches: folderMatches[candidate.id]) {
                    counts[candidate.id, default: 0] += 1
                }
            }
            let shown = items.filter { item in
                guard query.isEmpty else {
                    return item.entry.bareJID.lowercased().contains(query)
                        || displayName(for: item).lowercased().contains(query)
                        || ChatMessagePreview.text(for: item.entry).lowercased().contains(query)
                }
                return ChatsListViewModel.folder(folder, shows: item, matches: folderMatch)
            }
            if !shown.isEmpty {
                result[owner] = ChatsListViewModel.sorted(shown)
            }
        }
        if folderUnreadCounts != counts {
            folderUnreadCounts = counts
        }
        if chats != result {
            chats = result
        } else if namesChanged {
            objectWillChange.send()
        }
    }

    func isBlocked(_ jid: String, owner: BareJID) -> Bool {
        jid.lowercased() != owner.rawValue && blockedJIDs[owner, default: []].contains(jid.lowercased())
    }
}

// MARK: - Folders

extension ChatsListViewModel {
    /// Whether the active folder is one of the user's whose chats are still being asked for.
    var isFolderPending: Bool {
        folders.first { $0.id == activeFolderID }.map { !$0.builtin && folderMatches[$0.id] == nil } ?? false
    }

    /// Draw another folder: at once here, and as this device's choice in the
    /// backend (`tags select`, whose `tags Changed` comes back the same).
    func selectFolder(_ id: String) {
        guard id != activeFolderID, folders.contains(where: { $0.id == id }) else { return }
        activeFolderID = id
        applyFilter()
        scheduleFolderMatch(delay: .zero)
        guard let api = try? appEnv.api() else { return }
        Task { try? await api.tagsSelect(id) }
    }

    /// The name and address of the chat a found message sits in, as its row would draw them.
    func chat(of hit: ChatListMessageHit) -> (entry: ChatEntry?, name: String) {
        let rows = allChats[hit.owner] ?? [:]
        let entry = rows[hit.chatJID] ?? rows[RoomAddress.chat(ChatEntry.stripJoin(hit.chatJID))]
        if let entry {
            return (entry, displayName(for: ChatListItem(owner: hit.owner, entry: entry)))
        }
        let bare = ChatEntry.stripJoin(hit.chatJID)
        return (nil, (try? BareJID(bare))?.localpart ?? bare)
    }
}

private extension ChatsListViewModel {
    /// The folders as the backend keeps them; a backend that answers none
    /// (no tags module) leaves the built-in three.
    func loadFolders() async {
        guard let api = try? appEnv.api(), let tags = try? await api.tagsList(), !tags.isEmpty else { return }
        let active = (try? await api.tagsActive()) ?? activeFolderID
        takeFolders(tags, active: active, filtersChanged: false)
    }

    /// The folders and the active one, from `tags list` or `tags Changed`.
    /// A changed list may have changed what a folder shows, so its matches
    /// are asked again; a folder gone (removed on another device) falls back to All.
    func takeFolders(_ tags: [TackyTypes.Tag], active: String, filtersChanged: Bool) {
        let list = tags.isEmpty ? ChatListFolder.builtIn : tags.map(ChatListFolder.init)
        if folders != list {
            folders = list
        }
        let id = list.contains { $0.id == active } ? active : ChatListFolder.allID
        if activeFolderID != id {
            activeFolderID = id
        }
        let filters = Dictionary(tags.map { ($0.id, $0.filter) }, uniquingKeysWith: { _, last in last })
        folderMatches = folderMatches.filter { id, _ in
            guard let filter = filters[id] else { return false }
            return !filtersChanged || folderFilters[id] == filter
        }
        folderFilters = filters
        applyFilter()
        scheduleFolderMatch(delay: .zero)
    }

    /// Ask `tags match` for every folder of the user's, the active one
    /// first, once a burst has settled: each chip counts its unread chats,
    /// not only the drawn one's. The built-in three are judged here.
    func scheduleFolderMatch(delay: Duration = .milliseconds(250)) {
        let custom = folders.filter { !$0.builtin }.sorted { first, _ in first.id == activeFolderID }
        guard !custom.isEmpty else { return }
        folderMatchTask?.cancel()
        folderMatchTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            for folder in custom {
                guard let self, !Task.isCancelled, let api = try? appEnv.api() else { return }
                guard let found = try? await api.tagsMatch(folder.id), !Task.isCancelled else { continue }
                let ids = Set(found.map { "\($0.acc)|\($0.jid)" })
                guard folderMatches[folder.id] != ids else { continue }
                folderMatches[folder.id] = ids
                applyFilter()
            }
        }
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
        delivered.filter { $0.thread == thread }.map(\.identifier)
    }

    static func withdraw(account: BareJID, chat: String) {
        let chatThread = Self.thread(account: account, chat: chat)
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let withdrawn = Self.identifiers(
                in: chatThread,
                of: delivered.map { (identifier: $0.request.identifier, thread: $0.request.content.threadIdentifier) }
            )
            guard !withdrawn.isEmpty else { return }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: withdrawn)
        }
    }
}
