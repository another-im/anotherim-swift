import Foundation

/// Rows past the read point that name us and have not been on screen
/// this visit, oldest first: the mentions button's count and its jumps.
struct ChatMentions {
    private(set) var unread: [Int64] = []
    private var seen: Set<Int64> = []
    /// the rows of the mentions found, by their stamps: the read point is moved by a row's id
    private var rowIDs: [Int64: String] = [:]

    /// The rows found that are past the read point and new to this visit; false when there was none.
    mutating func add(_ rows: [(Int64, String)], after markedRead: Int64) -> Bool {
        let fresh = rows.map(\.0).filter { $0 > markedRead && !seen.contains($0) && !unread.contains($0) }
        guard !fresh.isEmpty else { return false }
        for (timestamp, id) in rows where !id.isEmpty { rowIDs[timestamp] = id }
        unread = (unread + fresh).sorted()
        return true
    }

    /// A mention the list shows is seen.
    mutating func dropShown(_ shown: Set<ChatScreenItem.ID>) {
        guard !unread.isEmpty else { return }
        let shownNow = unread.filter { shown.contains(ChatScreenItem.messageID($0)) }
        guard !shownNow.isEmpty else { return }
        seen.formUnion(shownNow)
        unread.removeAll { shownNow.contains($0) }
    }

    /// The oldest mention not seen yet, seen from now on.
    mutating func next() -> Int64? {
        guard let next = unread.first else { return nil }
        seen.insert(next)
        unread.removeFirst()
        return next
    }

    /// Every mention seen; the newest of them and its row id, to move the read point to.
    mutating func readAll() -> (timestamp: Int64, rowID: String)? {
        guard let newest = unread.last, let rowID = rowIDs[newest] else { return nil }
        seen.formUnion(unread)
        unread = []
        return (newest, rowID)
    }

    mutating func remove(_ timestamp: Int64) {
        unread.removeAll { $0 == timestamp }
    }

    mutating func read(upTo timestamp: Int64) {
        unread.removeAll { $0 <= timestamp }
    }

    // the @ button's words

    static var nextTitle: String { String(localized: "Chat.nextMention", defaultValue: "Next mention") }
    static var markReadTitle: String { String(localized: "Chat.mentions.markRead", defaultValue: "Mark all mentions as read") }
}
