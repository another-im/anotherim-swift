import AnotherXMPPC
import Foundation
import SwiftUI

struct CallHistoryListItem: Equatable, Identifiable {
    struct ID: Hashable {
        let owner: BareJID
        let sessionID: String
    }

    let owner: BareJID
    let call: XMPPCallHistoryItem
    let displayName: String

    var id: ID {
        ID(owner: owner, sessionID: call.sessionID)
    }
}

@MainActor
final class CallsListViewModel: ObservableObject {
    @Published private(set) var items: [CallHistoryListItem] = []
    @Published private(set) var totalUnseenMissedCount: UInt64 = 0
    @Published private(set) var hasLoaded = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var loadError: String?

    private struct OwnerHistory {
        var items: [XMPPCallHistoryItem] = []
        var before: XMPPCallHistoryCursor?
        var hasMore = false
        var unseenMissedCount: UInt64 = 0
        var loadedPageCount = 0
    }

    private static let pageSize = 50

    private let appEnv: AppEnvironment
    private var histories: [BareJID: OwnerHistory] = [:]
    private var rosterNames: [BareJID: [BareJID: String]] = [:]
    private var enabledOwners: Set<BareJID> = []
    private var reloadingOwners: Set<BareJID> = []
    private var markingSeen: Set<CallHistoryListItem.ID> = []
    private var hiding: Set<CallHistoryListItem.ID> = []
    private var eventsTask: Task<Void, Never>?
    private var refreshRequested = false
    private var accountScopeGeneration: UInt64 = 0

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    var hasMore: Bool {
        histories.values.contains { $0.hasMore }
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

        var firstError: Error?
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

    func markSeen(_ item: CallHistoryListItem) async {
        guard
            item.call.outcome == .missed,
            !item.call.seen,
            enabledOwners.contains(item.owner),
            markingSeen.insert(item.id).inserted
        else {
            return
        }
        defer { markingSeen.remove(item.id) }

        do {
            let runtime = try appEnv.xmppRuntime()
            try await runtime.markCallHistorySeen(
                sessionID: item.call.sessionID,
                account: item.owner
            )
            loadError = nil
        } catch {
            guard enabledOwners.contains(item.owner) else { return }
            loadError = error.localizedDescription
        }
    }

    func hide(_ item: CallHistoryListItem) async {
        guard
            enabledOwners.contains(item.owner),
            hiding.insert(item.id).inserted
        else {
            return
        }
        defer { hiding.remove(item.id) }

        do {
            let runtime = try appEnv.xmppRuntime()
            try await runtime.hideCallHistory(
                sessionID: item.call.sessionID,
                account: item.owner
            )
            loadError = nil
        } catch {
            guard enabledOwners.contains(item.owner) else { return }
            loadError = error.localizedDescription
        }
    }
}

private extension CallsListViewModel {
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

    func reloadAll(runtime: XMPPRuntime) async throws {
        let accounts = try await appEnv.accounts().filter(\.enabled)
        let owners = Set(accounts.map(\.bareJID))
        accountScopeGeneration &+= 1
        let generation = accountScopeGeneration
        enabledOwners = owners
        pruneOwners(keeping: owners)

        var firstError: Error?
        for account in accounts {
            try Task.checkCancellation()
            let owner = account.bareJID
            let pageCount = max(histories[owner]?.loadedPageCount ?? 0, 1)

            do {
                try await replaceHistory(
                    for: owner,
                    pageCount: pageCount,
                    runtime: runtime,
                    generation: generation
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                firstError = firstError ?? error
            }

            if
                generation == accountScopeGeneration,
                enabledOwners.contains(owner),
                let roster = try? await runtime.rosterSnapshot(for: owner)
            {
                updateRosterNames(roster, for: owner)
            }
        }

        if let firstError {
            throw firstError
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let owner = event.account, enabledOwners.contains(owner) else { return }

        switch event.kind {
        case .callHistoryChanged:
            if isRefreshing {
                refreshRequested = true
                return
            }
            accountScopeGeneration &+= 1
            await reloadHistory(for: owner, runtime: runtime)

        case .rosterChanged(let snapshot):
            updateRosterNames(snapshot, for: owner)

        default:
            break
        }
    }

    func reloadHistory(for owner: BareJID, runtime: XMPPRuntime) async {
        let generation = accountScopeGeneration
        let pageCount = max(histories[owner]?.loadedPageCount ?? 0, 1)
        reloadingOwners.insert(owner)
        defer { reloadingOwners.remove(owner) }

        do {
            try await replaceHistory(
                for: owner,
                pageCount: pageCount,
                runtime: runtime,
                generation: generation
            )
            loadError = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard generation == accountScopeGeneration, enabledOwners.contains(owner) else { return }
            loadError = error.localizedDescription
        }
    }
}

private extension CallsListViewModel {
    func replaceHistory(
        for owner: BareJID,
        pageCount: Int,
        runtime: XMPPRuntime,
        generation: UInt64
    ) async throws {
        var history = OwnerHistory()
        var before: XMPPCallHistoryCursor?

        for _ in 0 ..< pageCount {
            let page = try await runtime.callHistoryPage(
                pageSize: Self.pageSize,
                before: before,
                account: owner
            )
            guard isCurrent(owner: owner, generation: generation) else { return }

            history.items.append(contentsOf: page.items)
            history.before = page.before
            history.hasMore = page.hasMore
            history.unseenMissedCount = page.unseenMissedCount
            history.loadedPageCount += 1

            guard page.hasMore else { break }
            guard let nextBefore = page.before else {
                throw XMPPError.from(code: AXC_STATUS_CORRUPT)
            }
            before = nextBefore
        }

        guard isCurrent(owner: owner, generation: generation) else { return }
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
            let before = history.before
        else {
            return
        }

        let page = try await runtime.callHistoryPage(
            pageSize: Self.pageSize,
            before: before,
            account: owner
        )
        guard isCurrent(owner: owner, generation: generation) else { return }

        history.items.append(contentsOf: page.items)
        history.before = page.before
        history.hasMore = page.hasMore
        history.unseenMissedCount = page.unseenMissedCount
        history.loadedPageCount += 1
        histories[owner] = history
        rebuildPublishedState()
    }

    func isCurrent(owner: BareJID, generation: UInt64) -> Bool {
        generation == accountScopeGeneration
            && enabledOwners.contains(owner)
            && !Task.isCancelled
    }

    func updateRosterNames(_ snapshot: RosterSnapshot, for owner: BareJID) {
        rosterNames[owner] = snapshot.items.reduce(into: [:]) { result, item in
            let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.jid != owner, let name, !name.isEmpty {
                result[item.jid] = name
            }
        }
        rebuildPublishedState()
    }

    func pruneOwners(keeping owners: Set<BareJID>) {
        histories = histories.filter { owners.contains($0.key) }
        rosterNames = rosterNames.filter { owners.contains($0.key) }
        reloadingOwners.formIntersection(owners)
        markingSeen = Set(markingSeen.filter { owners.contains($0.owner) })
        hiding = Set(hiding.filter { owners.contains($0.owner) })
        rebuildPublishedState()
    }

    func rebuildPublishedState() {
        items = histories.flatMap { owner, history in
            history.items.map { call in
                CallHistoryListItem(
                    owner: owner,
                    call: call,
                    displayName: rosterNames[owner]?[call.peerJID]
                        ?? call.peerJID.rawValue
                )
            }
        }
        .sorted(by: Self.isOrderedBefore)

        totalUnseenMissedCount = histories.values.reduce(UInt64(0)) { total, history in
            let (value, overflow) = total.addingReportingOverflow(history.unseenMissedCount)
            return overflow ? UInt64.max : value
        }
    }

    static func isOrderedBefore(_ lhs: CallHistoryListItem, _ rhs: CallHistoryListItem) -> Bool {
        if lhs.call.startedAt != rhs.call.startedAt {
            return lhs.call.startedAt > rhs.call.startedAt
        }
        if lhs.owner != rhs.owner {
            return lhs.owner.rawValue < rhs.owner.rawValue
        }
        return lhs.call.sessionID > rhs.call.sessionID
    }
}
