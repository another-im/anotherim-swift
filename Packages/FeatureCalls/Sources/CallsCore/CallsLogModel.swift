import AnotherModels
import Foundation
import Observation

/// The calls log: every enabled account's calls, newest first, by day; all
/// or only the missed ones; read again on every change, a page more at the
/// end. A delete leaves the list at once and comes back if it is refused.
/// Calling back waits while a call is under way.
@MainActor
@Observable
public final class CallsLogModel {
    public enum Filter: Hashable, Sendable {
        case all, missed
    }

    /// One day's calls, newest first.
    public struct Day: Identifiable, Hashable, Sendable {
        public var day: Date
        public var items: [CallItem]
        public var id: Date { day }
    }

    public let client: CallsClient
    public private(set) var items: [CallItem] = []
    public private(set) var isLoaded = false
    public private(set) var isLoadingMore = false
    /// The last page read was not empty: there may be older calls.
    public private(set) var hasMore = true
    public var filter = Filter.all
    /// What went wrong, said once.
    public var error: String?
    public var calendar = Calendar.autoupdatingCurrent
    /// A call or group call is under way.
    public private(set) var isCallLive: Bool

    /// The Missed filter reads older pages until it shows this many (a page
    /// may hold none) or the log ends.
    static let screenful = 20

    public init(client: CallsClient) {
        self.client = client
        isCallLive = client.state().isLive
    }

    /// The shown calls by day, the newest day first.
    public var days: [Day] {
        var days: [Day] = []
        for item in items where shows(item) {
            let day = calendar.startOfDay(for: item.date)
            if days.last?.day == day {
                days[days.count - 1].items.append(item)
            } else {
                days.append(Day(day: day, items: [item]))
            }
        }
        return days
    }

    /// The last call shown: its row coming into view reads older ones.
    public var lastShown: CallItem? {
        items.last(where: shows)
    }

    private func shows(_ item: CallItem) -> Bool {
        filter == .all || item.log.isMissed
    }

    // MARK: Reading

    /// Read the log, then again on every change, and follow whether a call
    /// is under way, while it is shown.
    public func follow() async {
        async let calls: Void = followCalls()
        let changes = client.historyChanges()
        await reload()
        for await _ in changes {
            await reload()
        }
        await calls
    }

    private func followCalls() async {
        let changes = client.stateChanges()
        isCallLive = client.state().isLive
        for await state in changes {
            isCallLive = state.isLive
        }
    }

    /// The log from the newest, as many pages as were shown before.
    public func reload() async {
        do {
            var fresh = try await client.history(nil)
            var more = !fresh.isEmpty
            while more, fresh.count < items.count, let last = fresh.last {
                let page = try await client.history(last)
                fresh += page
                more = !page.isEmpty
            }
            items = fresh
            hasMore = more
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        isLoaded = true
    }

    /// The page after the last call read; under the Missed filter, pages
    /// until one more call is shown and a screenful is, or the log ends.
    public func loadMore() async {
        guard hasMore, !isLoadingMore, !items.isEmpty else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let wanted = max(items.count(where: shows) + 1, Self.screenful)
        do {
            // ponytail: a log with few missed calls is read to its end; a server-side filter if that grows slow.
            repeat {
                guard let last = items.last else { break }
                let page = try await client.history(last)
                let known = Set(items.map(\.id))
                items += page.filter { !known.contains($0.id) }
                hasMore = !page.isEmpty
            } while filter == .missed && hasMore && items.count(where: shows) < wanted
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The filter changed: read on if it shows less than a screenful.
    public func fill() async {
        guard filter == .missed, items.count(where: shows) < Self.screenful else { return }
        await loadMore()
    }

    // MARK: Acting

    public func delete(_ item: CallItem) async {
        items.removeAll { $0.id == item.id }
        do {
            try await client.delete(item)
        } catch {
            self.error = error.localizedDescription
            await reload()
        }
    }

    /// The same peer again, with the same media; not while a call is under way.
    public func callBack(_ item: CallItem) {
        guard !isCallLive else { return }
        client.start(item.peer, item.log.video)
    }
}

extension CallLog {
    /// Rang here and nobody answered: what the Missed filter keeps.
    var isMissed: Bool {
        outcome == .missed || (outcome == .unanswered && !outgoing)
    }
}
