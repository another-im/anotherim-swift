import Foundation
import SwiftUI

/// One row of the calls tab: a logged call and the name to show for its peer.
struct CallHistoryListItem: Equatable, Identifiable {
    let entry: CallHistoryEntry
    let displayName: String

    var id: CallHistoryEntry.ID {
        entry.id
    }

    var owner: BareJID {
        entry.owner
    }

    var peer: BareJID {
        entry.peer
    }

    var call: TackyCallLog {
        entry.call
    }

    var date: Date {
        entry.date
    }
}

/// The call history over `calls history` (the message rows whose content
/// is a call record, newest first, `-before` paging back), per enabled
/// account, re-read when a `message New` logs a call and on every `ready`.
/// A row the user deletes is hidden by the backend (`calls hide`, kept in
/// the account's settings); there is no seen flag, so the missed badge
/// counts the missed calls newer than the last visit to the tab,
/// remembered on this device.
@MainActor
final class CallsListViewModel: ObservableObject {
    @Published private(set) var items: [CallHistoryListItem] = []
    @Published private(set) var totalUnseenMissedCount: UInt64 = 0
    @Published private(set) var hasLoaded = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var loadError: String?

    private struct OwnerHistory {
        var entries: [CallHistoryEntry] = []
        var hasMore = false
        var loadedPageCount = 0
    }

    private static let pageSize = 50
    private static let seenUpToKey = "calls.history.seenUpTo"

    private let appEnv: AppEnvironment
    private var histories: [BareJID: OwnerHistory] = [:]
    private var rosterNames: [BareJID: [BareJID: String]] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var reloadingOwners: Set<BareJID> = []
    private var eventsTask: Task<Void, Never>?
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0
    /// Microseconds: missed calls up to here have been seen.
    private var seenUpTo: Int64

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        seenUpTo = Int64(UserDefaults.standard.double(forKey: Self.seenUpToKey))
    }

    deinit {
        eventsTask?.cancel()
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
                try await reloadAll(runtime: runtime)
                loadError = nil
            } catch is CancellationError {
                isRefreshing = false
                return
            } catch {
                loadError = error.localizedDescription
            }

            hasLoaded = true
            isRefreshing = false
        } while refreshRequested && !Task.isCancelled
    }

    func loadMore() async {
        guard !isLoadingMore, !isRefreshing else { return }

        let runtime: XMPPRuntime
        do {
            runtime = try appEnv.xmppRuntime()
        } catch {
            loadError = error.localizedDescription
            return
        }

        let generation = accountScopeGeneration
        isLoadingMore = true
        defer { isLoadingMore = false }

        var firstError: (any Error)?
        for owner in enabledOwners.sorted() {
            guard generation == accountScopeGeneration, !Task.isCancelled else { return }
            guard
                !reloadingOwners.contains(owner),
                histories[owner]?.hasMore == true
            else {
                continue
            }

            do {
                try await appendOlderPage(for: owner, runtime: runtime, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                firstError = firstError ?? error
            }
        }

        loadError = firstError?.localizedDescription
    }

    /// The tab was looked at: every missed call listed so far counts as seen.
    func markAllSeen() {
        let newest = items.map(\.entry.message.timestamp).max() ?? seenUpTo
        guard newest > seenUpTo else { return }
        seenUpTo = newest
        UserDefaults.standard.set(Double(newest), forKey: Self.seenUpToKey)
        rebuildPublishedState()
    }

    /// Place the same call again; the model's notice (a refusal, a denied
    /// permission) comes back for the row to show.
    /// Swipe to delete: off the list at once, `calls hide` behind it; a
    /// refusal reloads the account's history so the row comes back.
    func hide(_ item: CallHistoryListItem) async {
        histories[item.owner]?.entries.removeAll { $0.id == item.id }
        rebuildPublishedState()
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        do {
            try await runtime.api.callsHide(item.owner.rawValue, chat: item.peer.rawValue, id: item.entry.message.rowID)
        } catch {
            loadError = XMPPError.from(error).message
            await reloadHistory(for: item.owner, runtime: runtime)
        }
    }

    func callAgain(_ item: CallHistoryListItem) async -> String? {
        guard let calls = appEnv.calls else { return nil }
        return await calls.startCall(to: item.peer, account: item.owner)
    }
}

private extension CallsListViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        // Only what `handle` reads, picked before the main actor is woken:
        // a catch-up's thousands of rows are not calls.
        let events = await runtime.events { event in
            switch event.kind {
            case .messageNew(_, let message): return message.call != nil
            case .connectionState(.ready), .rosterChanged: return true
            default: return false
            }
        }
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event, runtime: runtime)
            }
            self?.eventsTask = nil
        }
    }

    func reloadAll(runtime: XMPPRuntime) async throws {
        let accounts = try await appEnv.accounts().filter(\.enabled)
        let owners = Set(accounts.map(\.bareJID))
        accountScopeGeneration &+= 1
        let generation = accountScopeGeneration
        enabledOwners = owners
        pruneOwners(keeping: owners)

        var firstError: (any Error)?
        for account in accounts {
            try Task.checkCancellation()
            let owner = account.bareJID
            let pageCount = max(histories[owner]?.loadedPageCount ?? 0, 1)

            do {
                try await replaceHistory(for: owner, pageCount: pageCount, runtime: runtime, generation: generation)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                firstError = firstError ?? error
            }

            await reloadRosterNames(for: owner, runtime: runtime, generation: generation)
        }

        if let firstError {
            throw firstError
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .messageNew(_, let message) where message.call != nil:
            await reloadHistory(for: owner, runtime: runtime, newestOnly: true)

        case .connectionState(.ready):
            await reloadHistory(for: owner, runtime: runtime, newestOnly: true)

        case .rosterChanged:
            await reloadRosterNames(for: owner, runtime: runtime, generation: accountScopeGeneration)

        default:
            break
        }
    }

    /// `newestOnly`: what came is new, and the older pages stay as they were read.
    func reloadHistory(for owner: BareJID, runtime: XMPPRuntime, newestOnly: Bool = false) async {
        if isRefreshing {
            refreshRequested = true
            return
        }
        let generation = accountScopeGeneration
        let pageCount = newestOnly ? 1 : max(histories[owner]?.loadedPageCount ?? 0, 1)
        reloadingOwners.insert(owner)
        defer { reloadingOwners.remove(owner) }

        do {
            try await replaceHistory(for: owner, pageCount: pageCount, keepingOlder: newestOnly, runtime: runtime, generation: generation)
            loadError = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            loadError = error.localizedDescription
        }
    }

    func reloadRosterNames(for owner: BareJID, runtime: XMPPRuntime, generation: UInt64) async {
        guard let rows = try? await runtime.api.rosterGet(owner.rawValue) else { return }
        guard isCurrent(owner: owner, generation: generation) else { return }
        rosterNames[owner] = rows.reduce(into: [:]) { result, item in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let jid = try? BareJID(item.jid), jid != owner else { return }
            result[jid] = name
        }
        rebuildPublishedState()
    }
}

private extension CallsListViewModel {
    func replaceHistory(
        for owner: BareJID,
        pageCount: Int,
        keepingOlder: Bool = false,
        runtime: XMPPRuntime,
        generation: UInt64
    ) async throws {
        var history = OwnerHistory()
        var before: Int64?

        for _ in 0 ..< pageCount {
            let rows = try await runtime.api.callsHistory(owner.rawValue, limit: Self.pageSize, before: before)
            guard isCurrent(owner: owner, generation: generation) else { return }

            history.entries.append(contentsOf: rows.compactMap { CallHistoryEntry(owner: owner, message: $0) })
            history.hasMore = rows.count >= Self.pageSize
            history.loadedPageCount += 1

            guard history.hasMore, let oldest = rows.last?.timestamp else { break }
            before = oldest
        }

        guard isCurrent(owner: owner, generation: generation) else { return }
        // the pages below join on where the fresh one reaches them; past a gap they are paged in again
        if keepingOlder, let held = histories[owner], let oldest = history.entries.last?.message.timestamp,
           held.entries.contains(where: { $0.message.timestamp >= oldest }) {
            history.entries += held.entries.filter { $0.message.timestamp < oldest }
            history.hasMore = held.hasMore
            history.loadedPageCount = max(held.loadedPageCount, 1)
        }
        histories[owner] = history
        rebuildPublishedState()
    }

    func appendOlderPage(
        for owner: BareJID,
        runtime: XMPPRuntime,
        generation: UInt64
    ) async throws {
        guard
            var history = histories[owner],
            history.hasMore,
            let oldest = history.entries.last?.message.timestamp
        else {
            return
        }

        let rows = try await runtime.api.callsHistory(owner.rawValue, limit: Self.pageSize, before: oldest)
        guard isCurrent(owner: owner, generation: generation) else { return }

        history.entries.append(contentsOf: rows.compactMap { CallHistoryEntry(owner: owner, message: $0) })
        history.hasMore = rows.count >= Self.pageSize
        history.loadedPageCount += 1
        histories[owner] = history
        rebuildPublishedState()
    }

    func isCurrent(owner: BareJID, generation: UInt64) -> Bool {
        generation == accountScopeGeneration
            && enabledOwners.contains(owner)
            && !Task.isCancelled
    }

    func pruneOwners(keeping owners: Set<BareJID>) {
        histories = histories.filter { owners.contains($0.key) }
        rosterNames = rosterNames.filter { owners.contains($0.key) }
        reloadingOwners.formIntersection(owners)
        rebuildPublishedState()
    }

    func rebuildPublishedState() {
        var seen: Set<CallHistoryEntry.ID> = []
        items = histories.flatMap { owner, history in
            history.entries.compactMap { entry -> CallHistoryListItem? in
                guard seen.insert(entry.id).inserted else { return nil }
                return CallHistoryListItem(
                    entry: entry,
                    displayName: rosterNames[owner]?[entry.peer] ?? entry.peer.rawValue
                )
            }
        }
        .sorted(by: Self.isOrderedBefore)

        let seenUpTo = seenUpTo
        totalUnseenMissedCount = UInt64(items.filter { $0.entry.isMissed && $0.entry.message.timestamp > seenUpTo }.count)
    }

    static func isOrderedBefore(_ lhs: CallHistoryListItem, _ rhs: CallHistoryListItem) -> Bool {
        if lhs.entry.message.timestamp != rhs.entry.message.timestamp {
            return lhs.entry.message.timestamp > rhs.entry.message.timestamp
        }
        return lhs.owner.rawValue < rhs.owner.rawValue
    }
}
