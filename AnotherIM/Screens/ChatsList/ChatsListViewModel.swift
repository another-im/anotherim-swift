import AnotherXMPPC
import Foundation
import SwiftUI

@MainActor
final class ChatsListViewModel: ObservableObject {
    @Published private(set) var chats: [BareJID: [ChatSummarySnapshot]] = [:]
    @Published private(set) var displayNames: [BareJID: [BareJID: String]] = [:]
    @Published private(set) var totalUnreadCount: UInt64 = 0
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
    private var allChats: [BareJID: [ChatSummarySnapshot]] = [:]
    private var blockedJIDs: [BareJID: Set<BareJID>] = [:]
    private var rosterNames: [BareJID: [BareJID: String]] = [:]
    private var nicknames: [BareJID: [BareJID: String]] = [:]
    private var vCardNames: [BareJID: [BareJID: String]] = [:]
    private var nickRefreshRequested: [BareJID: Set<BareJID>] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var synchronizingOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    var hasVisibleRows: Bool {
        chats.values.contains { !$0.isEmpty }
    }

    var hasAnyChats: Bool {
        allChats.contains { entry in
            entry.value.contains { !isBlocked($0.peerJID, owner: entry.key) }
        }
    }

    func displayName(for peerJID: BareJID, owner: BareJID) -> String {
        if peerJID == owner {
            return String(localized: .chatsListSelfNotes)
        }
        return displayNames[owner]?[peerJID]
            ?? peerJID.localpart
            ?? peerJID.rawValue
    }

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
                try await loadSnapshots(runtime: runtime)
                loadError = nil
                hasLoaded = true
            } catch is CancellationError {
                isRefreshing = false
                return
            } catch {
                loadError = error.localizedDescription
                hasLoaded = true
            }

            isRefreshing = false
        } while refreshRequested && !Task.isCancelled
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        synchronizingOwners.removeAll()
        updateSynchronizingState()
    }

    func block(owner: BareJID, peerJID: BareJID) async {
        guard peerJID != owner else { return }
        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
            }
            let operationID = try await runtime.block([peerJID.rawValue], account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        } catch {
            loadError = error.localizedDescription
        }
    }
}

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

    func loadSnapshots(runtime: XMPPRuntime) async throws {
        let accounts = try await appEnv.accounts().filter(\.enabled)
        let owners = Set(accounts.map(\.bareJID))
        accountScopeGeneration &+= 1
        let generation = accountScopeGeneration
        enabledOwners = owners
        pruneOwners(keeping: owners)

        for account in accounts {
            guard !Task.isCancelled else { throw CancellationError() }

            let owner = account.bareJID
            if let blockingSnapshot = try? await runtime.blockingSnapshot(for: owner) {
                guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
                updateBlocking(blockingSnapshot, for: owner)
            }
            let chatSnapshot = try await runtime.chatSnapshot(for: owner)
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            update(chatSnapshot, for: owner)

            if let rosterSnapshot = try? await runtime.rosterSnapshot(for: owner) {
                guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
                updateRosterNames(rosterSnapshot, for: owner)
                rebuildDisplayNames(for: owner)
                applyFilter()
            }

            await refreshMetadata(
                for: allChats[owner] ?? [],
                owner: owner,
                runtime: runtime,
                generation: generation
            )
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .chatsChanged(let snapshot):
            update(snapshot, for: owner)
            await refreshMetadata(
                for: allChats[owner] ?? [],
                owner: owner,
                runtime: runtime,
                generation: accountScopeGeneration
            )
            loadError = nil

        case .rosterChanged(let snapshot):
            updateRosterNames(snapshot, for: owner)
            rebuildDisplayNames(for: owner)
            applyFilter()

        case .nickChanged(let snapshot):
            updateNickname(snapshot.value, jid: snapshot.jid, owner: owner)
            rebuildDisplayNames(for: owner)
            applyFilter()

        case .vCardChanged(let jid, let vCard):
            let value = normalized(vCard?.fullName) ?? normalized(vCard?.nickname)
            updateVCardName(value, jid: jid, owner: owner)
            rebuildDisplayNames(for: owner)
            applyFilter()

        case .blockingChanged:
            if let snapshot = try? await runtime.blockingSnapshot(for: owner) {
                updateBlocking(snapshot, for: owner)
            }

        case .messageSyncStarted(let sync):
            guard sync.dialogJID == nil else { return }
            synchronizingOwners.insert(owner)
            updateSynchronizingState()

        case .sessionReady(let resumed):
            if !resumed {
                await reloadChats(for: owner, runtime: runtime)
            } else {
                await refreshMetadata(
                    for: allChats[owner] ?? [],
                    owner: owner,
                    runtime: runtime,
                    generation: accountScopeGeneration
                )
            }

        case .messageSyncFinished(let sync):
            guard sync.dialogJID == nil else { return }
            synchronizingOwners.remove(owner)
            updateSynchronizingState()
            await reloadChats(for: owner, runtime: runtime)

        case .messageSyncFailed(let sync, _):
            guard sync?.dialogJID == nil else { return }
            synchronizingOwners.remove(owner)
            updateSynchronizingState()
            await reloadChats(for: owner, runtime: runtime)

        case .initialSyncComplete:
            synchronizingOwners.remove(owner)
            updateSynchronizingState()
            await reloadChats(for: owner, runtime: runtime)

        case .lifecycleChanged(let state):
            if state == .synchronizing {
                synchronizingOwners.insert(owner)
            } else {
                synchronizingOwners.remove(owner)
            }
            updateSynchronizingState()

        default:
            break
        }
    }
}

private extension ChatsListViewModel {
    func reloadChats(for owner: BareJID, runtime: XMPPRuntime) async {
        let generation = accountScopeGeneration
        do {
            let snapshot = try await runtime.chatSnapshot(for: owner)
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            update(snapshot, for: owner)
            await refreshMetadata(
                for: allChats[owner] ?? [],
                owner: owner,
                runtime: runtime,
                generation: generation
            )
            loadError = nil
        } catch {
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            loadError = error.localizedDescription
        }
    }

    func refreshMetadata(for items: [ChatSummarySnapshot], owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        let currentJIDs = Set(items.map(\.peerJID))
        let canRefreshNick = await runtime.state(for: owner).permitsOnlineActions
        var nickValues = nicknames[owner, default: [:]].filter { currentJIDs.contains($0.key) }
        var vCardValues = vCardNames[owner, default: [:]].filter { currentJIDs.contains($0.key) }

        for item in items {
            guard
                !Task.isCancelled,
                generation == accountScopeGeneration,
                enabledOwners.contains(owner)
            else {
                return
            }

            if item.peerJID == owner {
                nickValues.removeValue(forKey: owner)
                vCardValues.removeValue(forKey: owner)
                continue
            }

            if let nick = try? await runtime.nickSnapshot(for: item.peerJID, account: owner) {
                if let value = normalized(nick.value) {
                    nickValues[item.peerJID] = value
                } else {
                    nickValues.removeValue(forKey: item.peerJID)
                }
            } else {
                nickValues.removeValue(forKey: item.peerJID)
                if
                    canRefreshNick,
                    rosterNames[owner]?[item.peerJID] == nil,
                    !nickRefreshRequested[owner, default: []].contains(item.peerJID),
                    (try? await runtime.fetchNick(item.peerJID, account: owner)) != nil
                {
                    nickRefreshRequested[owner, default: []].insert(item.peerJID)
                }
            }

            if let vCard = try? await runtime.vCardSnapshot(for: item.peerJID, account: owner) {
                let value = normalized(vCard.fullName) ?? normalized(vCard.nickname)
                if let value {
                    vCardValues[item.peerJID] = value
                } else {
                    vCardValues.removeValue(forKey: item.peerJID)
                }
            } else {
                vCardValues.removeValue(forKey: item.peerJID)
            }
        }

        guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
        nicknames[owner] = nickValues
        vCardNames[owner] = vCardValues
        rebuildDisplayNames(for: owner)
        applyFilter()
    }

    func update(_ snapshot: ChatSnapshot, for owner: BareJID) {
        var items = snapshot.items
        if !items.contains(where: { $0.peerJID == owner }) {
            items.insert(.empty(peerJID: owner), at: 0)
        }
        allChats[owner] = items
        pruneMetadata(for: owner)
        rebuildDisplayNames(for: owner)
        updateUnreadCount()
        applyFilter()
        hasLoaded = true
    }

    func updateRosterNames(_ snapshot: RosterSnapshot, for owner: BareJID) {
        rosterNames[owner] = snapshot.items.reduce(into: [:]) { result, item in
            if item.jid != owner, let name = normalized(item.name) {
                result[item.jid] = name
            }
        }
    }

    func updateNickname(_ value: String?, jid: BareJID, owner: BareJID) {
        if let value = normalized(value) {
            nicknames[owner, default: [:]][jid] = value
        } else {
            nicknames[owner]?[jid] = nil
        }
    }

    func updateVCardName(_ value: String?, jid: BareJID, owner: BareJID) {
        if let value = normalized(value) {
            vCardNames[owner, default: [:]][jid] = value
        } else {
            vCardNames[owner]?[jid] = nil
        }
    }

    func rebuildDisplayNames(for owner: BareJID) {
        guard let items = allChats[owner] else {
            displayNames[owner] = nil
            return
        }

        displayNames[owner] = items.reduce(into: [:]) { result, item in
            let peerJID = item.peerJID
            if peerJID == owner {
                result[peerJID] = String(localized: .chatsListSelfNotes)
            } else {
                result[peerJID] = rosterNames[owner]?[peerJID]
                    ?? nicknames[owner]?[peerJID]
                    ?? vCardNames[owner]?[peerJID]
                    ?? peerJID.localpart
                    ?? peerJID.rawValue
            }
        }
    }
}

private extension ChatsListViewModel {
    func pruneMetadata(for owner: BareJID) {
        let currentJIDs = Set(allChats[owner, default: []].map(\.peerJID))
        nicknames[owner] = nicknames[owner, default: [:]].filter { currentJIDs.contains($0.key) }
        vCardNames[owner] = vCardNames[owner, default: [:]].filter { currentJIDs.contains($0.key) }
    }

    func pruneOwners(keeping owners: Set<BareJID>) {
        allChats = allChats.filter { owners.contains($0.key) }
        displayNames = displayNames.filter { owners.contains($0.key) }
        rosterNames = rosterNames.filter { owners.contains($0.key) }
        nicknames = nicknames.filter { owners.contains($0.key) }
        vCardNames = vCardNames.filter { owners.contains($0.key) }
        blockedJIDs = blockedJIDs.filter { owners.contains($0.key) }
        nickRefreshRequested = nickRefreshRequested.filter { owners.contains($0.key) }
        synchronizingOwners.formIntersection(owners)
        updateSynchronizingState()
        updateUnreadCount()
        applyFilter()
    }

    func updateUnreadCount() {
        totalUnreadCount = allChats
            .flatMap { entry in
                entry.value.filter { !isBlocked($0.peerJID, owner: entry.key) }
            }
            .reduce(UInt64(0)) { total, chat in
                let (value, overflow) = total.addingReportingOverflow(chat.unreadCount)
                return overflow ? UInt64.max : value
            }
    }

    func updateSynchronizingState() {
        isSynchronizing = !synchronizingOwners.isEmpty
    }

    func applyFilter() {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        chats = allChats.reduce(into: [:]) { result, entry in
            let owner = entry.key
            let values = entry.value.filter { chat in
                guard !isBlocked(chat.peerJID, owner: owner) else { return false }
                return query.isEmpty
                    || chat.peerJID.rawValue.lowercased().contains(query)
                    || displayName(for: chat.peerJID, owner: owner).lowercased().contains(query)
                    || chat.preview?.lowercased().contains(query) == true
            }
            if !values.isEmpty {
                result[owner] = values
            }
        }
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    func updateBlocking(_ snapshot: BlockingSnapshot, for owner: BareJID) {
        blockedJIDs[owner] = Set(snapshot.jids.compactMap { try? BareJID($0) })
        updateUnreadCount()
        applyFilter()
    }

    func isBlocked(_ jid: BareJID, owner: BareJID) -> Bool {
        jid != owner && blockedJIDs[owner, default: []].contains(jid)
    }
}
