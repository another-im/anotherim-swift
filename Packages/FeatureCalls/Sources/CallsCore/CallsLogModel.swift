import AnotherModels
import Foundation
import Observation

/// The calls log: every enabled account's calls, newest first, by day; all
/// or only the missed ones; read again on every change, a page more at the
/// end. A delete leaves the list at once and comes back if it is refused.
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

    public init(client: CallsClient) {
        self.client = client
    }

    /// The shown calls by day, the newest day first.
    public var days: [Day] {
        var days: [Day] = []
        for item in items where filter == .all || item.log.isMissed {
            let day = calendar.startOfDay(for: item.date)
            if days.last?.day == day {
                days[days.count - 1].items.append(item)
            } else {
                days.append(Day(day: day, items: [item]))
            }
        }
        return days
    }

    // MARK: Reading

    /// Read the log, then again on every change, while it is shown.
    public func follow() async {
        let changes = client.historyChanges()
        await reload()
        for await _ in changes {
            await reload()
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

    /// The page after the last call shown.
    public func loadMore() async {
        guard hasMore, !isLoadingMore, let last = items.last else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await client.history(last)
            let known = Set(items.map(\.id))
            items += page.filter { !known.contains($0.id) }
            hasMore = !page.isEmpty
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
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

    /// The same peer again, with the same media.
    public func callBack(_ item: CallItem) {
        client.start(item.peer, item.log.video)
    }
}

extension CallLog {
    /// Rang here and nobody answered: what the Missed filter keeps.
    var isMissed: Bool {
        outcome == .missed || (outcome == .unanswered && !outgoing)
    }
}
