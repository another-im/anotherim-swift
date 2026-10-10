import Foundation
import SwiftUI
import UserNotifications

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
/// account, kept live by `chatlist Item` / `Remove` / `Changed` and
/// `chats Updated`, the block list beside it (NOTIFY.md §4), and the mute
/// mirror fed after every full read (NOTIFY.md §2, TACKY-MIGRATION.md §8.3).
@MainActor
final class ChatsListViewModel: ObservableObject {
    /// The rows on screen, per account, filtered and sorted.
    @Published private(set) var chats: [BareJID: [ChatListItem]] = [:]
    @Published private(set) var totalUnreadCount: UInt64 = 0
    /// The count last put on the app icon; -1 before the first.
    private var appBadge = -1
    @Published private(set) var hasLoaded = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var isSynchronizing = false
    @Published private(set) var loadError: String?
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    /// Every row the backend gave, per account, unsorted and unfiltered.
    private var allChats: [BareJID: [String: ChatEntry]] = [:]
    private var blockedJIDs: [BareJID: Set<String>] = [:]
    /// Names resolved outside the row (`nick get`, `vcard`), per account and chat.
    private var resolvedNames: [BareJID: [String: String]] = [:]
    private var nameLookupRequested: [BareJID: Set<String>] = [:]
    private var vcardFetchRequested: [BareJID: Set<String>] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var readyOwners: Set<BareJID> = []
    private var synchronizingOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?
    private var reloadTasks: [BareJID: Task<Void, Never>] = [:]
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
        for task in reloadTasks.values {
            task.cancel()
        }
    }

    var hasVisibleRows: Bool {
        chats.values.contains { !$0.isEmpty }
    }

    var hasAnyChats: Bool {
        allChats.contains { owner, rows in
            rows.values.contains { !isBlocked($0.bareJID, owner: owner) }
        }
    }

    /// The row's name: the backend's, else a resolved nick or vCard name, else the localpart.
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

    func mute(_ item: ChatListItem, choice: MuteChoice) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.mute(api: api, owner: item.owner, jid: item.entry.jid, choice: choice)
    }

    func unmute(_ item: ChatListItem) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.unmute(api: api, owner: item.owner, jid: item.entry.jid)
    }

    /// Leave a group and hide its row (web's "Leave and close", GROUPCHATS-SPEC.md §3.2).
    func leaveRoom(_ item: ChatListItem) async {
        guard item.entry.isRoom, let peer = item.peer, let api = try? appEnv.api() else { return }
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

    func setPinned(_ item: ChatListItem, pinned: Bool) async {
        guard let api = try? appEnv.api() else { return }
        if pinned {
            await api.chatPin(item.owner.rawValue, jid: item.entry.jid)
        } else {
            await api.chatUnpin(item.owner.rawValue, jid: item.entry.jid)
        }
    }
}

extension ChatsListViewModel {
    /// Which rows the list draws: every chat, rooms included, except one the
    /// user closed (`chatlist close`, as web's "Leave and close"); it comes
    /// back with its next message. The chat screen's forward picker applies
    /// the same rule.
    nonisolated static func isListed(_ entry: ChatEntry) -> Bool {
        RoomPresentation.isListed(entry)
    }

    /// Pinned rows first, the first pinned on top (place 1, as anotherim-js's
    /// `byPin`, so a pin order synced from another device reads the same),
    /// then by the last activity, newest first.
    nonisolated static func sorted(_ items: [ChatListItem]) -> [ChatListItem] {
        items.sorted { lhs, rhs in
            let lhsPinned = lhs.entry.pinned > 0
            let rhsPinned = rhs.entry.pinned > 0
            if lhsPinned != rhsPinned { return lhsPinned }
            if lhsPinned, lhs.entry.pinned != rhs.entry.pinned { return lhs.entry.pinned < rhs.entry.pinned }
            if lhs.entry.lastActivity != rhs.entry.lastActivity { return lhs.entry.lastActivity > rhs.entry.lastActivity }
            return lhs.entry.jid < rhs.entry.jid
        }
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

    func loadAll(runtime: XMPPRuntime) async throws {
        let accounts = try await appEnv.accounts().filter(\.enabled)
        let owners = Set(accounts.map(\.bareJID))
        accountScopeGeneration &+= 1
        let generation = accountScopeGeneration
        enabledOwners = owners
        pruneOwners(keeping: owners)

        for account in accounts {
            guard !Task.isCancelled else { throw CancellationError() }
            let owner = account.bareJID
            if case .ready = await runtime.state(for: owner) {
                readyOwners.insert(owner)
            }
            await loadBlocking(for: owner, runtime: runtime)
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            try await loadChats(for: owner, runtime: runtime)
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            await resolveNames(for: owner, runtime: runtime, generation: generation)
        }
    }

    /// `chatlist get` for one account; every full read feeds the mute mirror.
    func loadChats(for owner: BareJID, runtime: XMPPRuntime) async throws {
        let entries = try await runtime.api.chatList(owner.rawValue)
        guard enabledOwners.contains(owner) else { return }
        var rows: [String: ChatEntry] = [:]
        for entry in entries where ChatsListViewModel.isListed(entry) {
            rows[entry.jid] = entry
        }
        allChats[owner] = rows
        appEnv.noteMutes(account: owner, entries: entries)
        pruneNames(for: owner)
        updateUnreadCount()
        applyFilter()
        hasLoaded = true
    }

    func loadBlocking(for owner: BareJID, runtime: XMPPRuntime) async {
        guard let list = try? await runtime.api.blockingList(owner.rawValue) else { return }
        guard enabledOwners.contains(owner) else { return }
        blockedJIDs[owner] = Set(list.map { $0.lowercased() })
        updateUnreadCount()
        applyFilter()
    }

    /// Reload one account's list, coalescing bursts (a `chats Updated` per message).
    func scheduleReload(for owner: BareJID, runtime: XMPPRuntime, delay: Duration = .milliseconds(250)) {
        guard reloadTasks[owner] == nil else { return }
        let generation = accountScopeGeneration
        reloadTasks[owner] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            reloadTasks[owner] = nil
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            do {
                try await loadChats(for: owner, runtime: runtime)
                await resolveNames(for: owner, runtime: runtime, generation: generation)
                loadError = nil
            } catch {
                guard generation == accountScopeGeneration else { return }
                loadError = XMPPError.from(error).message
            }
        }
    }

    // MARK: - Names

    /// For rows the backend gave no name: `nick get`, then one `vcard fetch`
    /// per chat per session while the account is online. (`vcard get` is the
    /// account's own card, never a contact's.)
    func resolveNames(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let rows = (allChats[owner] ?? [:]).values.filter { $0.name.isEmpty && !$0.selfChat && $0.bareJID != owner.rawValue }
        for entry in rows {
            guard !Task.isCancelled, generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            let jid = entry.bareJID
            guard resolvedNames[owner]?[jid] == nil else { continue }

            // The local answers, once per chat and session.
            if nameLookupRequested[owner, default: []].insert(jid).inserted {
                if let nick = try? await runtime.api.nickGet(owner.rawValue, jid: jid), let value = normalized(nick) {
                    resolvedNames[owner, default: [:]][jid] = value
                    continue
                }
            }
            // The network answer, once per chat and session, only while online.
            guard readyOwners.contains(owner), vcardFetchRequested[owner, default: []].insert(jid).inserted else { continue }
            if let card = try? await runtime.api.vcardFetch(owner.rawValue, jid: jid),
               let value = normalized(card.fullName) ?? normalized(card.nickname)
            {
                resolvedNames[owner, default: [:]][jid] = value
            }
        }
        guard generation == accountScopeGeneration else { return }
        applyFilter()
    }

    func refreshName(for owner: BareJID, jid: String, runtime: XMPPRuntime) async {
        guard enabledOwners.contains(owner) else { return }
        if let nick = try? await runtime.api.nickGet(owner.rawValue, jid: jid), let value = normalized(nick) {
            resolvedNames[owner, default: [:]][jid] = value
        } else {
            resolvedNames[owner]?[jid] = nil
        }
        applyFilter()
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
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .chatListItem(let entry):
            upsert(entry, for: owner)
            if entry.name.isEmpty, !entry.selfChat, resolvedNames[owner]?[entry.bareJID] == nil {
                await resolveNames(for: owner, runtime: runtime, generation: accountScopeGeneration)
            }

        case .chatListRemove(let jid):
            remove(jid: jid, for: owner)

        case .chatListChanged:
            scheduleReload(for: owner, runtime: runtime, delay: .zero)

        case .chatUpdated:
            // A new message: the row's `chatlist Item` follows with the new
            // `last_activity`; re-sort now and re-read once the burst is over.
            applyFilter()
            scheduleReload(for: owner, runtime: runtime)

        case .messageCleared:
            scheduleReload(for: owner, runtime: runtime, delay: .zero)

        case .blockingChanged(let list):
            blockedJIDs[owner] = Set(list.map { $0.lowercased() })
            updateUnreadCount()
            applyFilter()

        case .connectionState(let state):
            switch state {
            case .ready:
                readyOwners.insert(owner)
                synchronizingOwners.remove(owner)
                await loadBlocking(for: owner, runtime: runtime)
                scheduleReload(for: owner, runtime: runtime, delay: .zero)

            case .synchronizing:
                readyOwners.remove(owner)
                synchronizingOwners.insert(owner)

            default:
                readyOwners.remove(owner)
                synchronizingOwners.remove(owner)
            }
            updateSynchronizingState()

        case .messageCatchupStarted(let jid) where jid.isEmpty:
            synchronizingOwners.insert(owner)
            updateSynchronizingState()

        case .messageCatchupDone(let jid, _) where jid.isEmpty:
            synchronizingOwners.remove(owner)
            updateSynchronizingState()
            scheduleReload(for: owner, runtime: runtime, delay: .zero)

        case .nickChanged(let jid):
            await refreshName(for: owner, jid: ChatEntry.stripJoin(jid), runtime: runtime)

        case .vcardUpdate:
            // Whose card changed is not said: the rows without a name are asked again.
            for jid in (resolvedNames[owner] ?? [:]).keys {
                await refreshName(for: owner, jid: jid, runtime: runtime)
            }

        case .messageOwnRead(let jid, _):
            // The read point moved (here or on another device): the delivered
            // notifications of that chat are withdrawn (identifiers `<acc>|<jid>…`).
            ChatNotificationWithdrawal.withdraw(account: owner, chat: ChatEntry.stripJoin(jid))

        default:
            break
        }
    }

    func upsert(_ entry: ChatEntry, for owner: BareJID) {
        guard ChatsListViewModel.isListed(entry) else {
            remove(jid: entry.jid, for: owner)
            return
        }
        allChats[owner, default: [:]][entry.jid] = entry
        updateUnreadCount()
        applyFilter()
        hasLoaded = true
    }

    func remove(jid: String, for owner: BareJID) {
        guard allChats[owner]?.removeValue(forKey: jid) != nil else { return }
        resolvedNames[owner]?[ChatEntry.stripJoin(jid)] = nil
        updateUnreadCount()
        applyFilter()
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
        blockedJIDs = blockedJIDs.filter { owners.contains($0.key) }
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

    func updateUnreadCount() {
        var total: UInt64 = 0
        for (owner, rows) in allChats {
            for entry in rows.values where !isBlocked(entry.bareJID, owner: owner) && entry.unread > 0 {
                let (value, overflow) = total.addingReportingOverflow(UInt64(entry.unread))
                total = overflow ? UInt64.max : value
            }
        }
        totalUnreadCount = total
        updateAppBadge()
    }

    /// The app icon's count -- the Dock's on the Mac, the Home Screen's on
    /// an iPhone or iPad -- anotherim-js's rule (state/unread.ts): the rows'
    /// unread over the accounts shown, a muted chat left out, mentions in
    /// it too. Sent only when it changes.
    private func updateAppBadge() {
        var count = 0
        for (owner, rows) in allChats {
            for entry in rows.values where entry.unread > 0 && !entry.isMuted() && !isBlocked(entry.bareJID, owner: owner) {
                count += Int(clamping: entry.unread)
            }
        }
        guard count != appBadge else { return }
        appBadge = count
        UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
    }

    func updateSynchronizingState() {
        isSynchronizing = !synchronizingOwners.isEmpty
    }

    func applyFilter() {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        var result: [BareJID: [ChatListItem]] = [:]
        for (owner, rows) in allChats {
            let items = rows.values
                .filter { !isBlocked($0.bareJID, owner: owner) }
                .map { ChatListItem(owner: owner, entry: $0) }
                .filter { item in
                    guard !query.isEmpty else { return true }
                    return item.entry.bareJID.lowercased().contains(query)
                        || displayName(for: item).lowercased().contains(query)
                        || ChatMessagePreview.text(for: item.entry).lowercased().contains(query)
                }
            if !items.isEmpty {
                result[owner] = ChatsListViewModel.sorted(items)
            }
        }
        chats = result
    }

    func isBlocked(_ jid: String, owner: BareJID) -> Bool {
        jid.lowercased() != owner.rawValue && blockedJIDs[owner, default: []].contains(jid.lowercased())
    }
}

// MARK: - Notification withdrawal

/// The push extension delivers a notification per message under an
/// identifier that starts with `<account>|<chat jid>` (the extension person
/// matches this scheme); when the chat's read point moves, those are taken
/// off the lock screen here (C12: "notifications for a chat are withdrawn
/// when its read point moves").
enum ChatNotificationWithdrawal {
    static func identifierPrefix(account: BareJID, chat: String) -> String {
        "\(account.rawValue)|\(chat.lowercased())"
    }

    static func withdraw(account: BareJID, chat: String) {
        let prefix = identifierPrefix(account: account, chat: chat)
        UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
            let identifiers = delivered
                .map(\.request.identifier)
                .filter { $0.hasPrefix(prefix) }
            guard !identifiers.isEmpty else { return }
            // The shared center again rather than one captured: it is not Sendable.
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }
}
