import Foundation

/// The rows of a group chat past the read point that name us and were not
/// jumped to yet this visit, oldest first: the @ button's count and its
/// jumps (anotherim-js state/mention-jump.ts). A plain value the chat's
/// model keeps; it never reads the store itself (`ChatMentions.seek`).
struct ChatMentions: Equatable {
    /// How far past the read point mentions are looked for: pages of rows, so many of them.
    static let page = 200
    static let pages = 5

    private(set) var unread: [Int64] = []
    private var seen: Set<Int64> = []

    var count: Int { unread.count }
    var isEmpty: Bool { unread.isEmpty }

    /// Takes the rows found that are past the read point and new to this
    /// visit; false when there was none.
    @discardableResult
    mutating func add(_ timestamps: [Int64], after markedRead: Int64) -> Bool {
        let fresh = Set(timestamps).filter { $0 > markedRead && !seen.contains($0) && !unread.contains($0) }
        guard !fresh.isEmpty else { return false }
        unread = (unread + fresh).sorted()
        return true
    }

    /// The oldest mention not jumped to yet, seen from now on.
    mutating func next() -> Int64? {
        guard let next = unread.first else { return nil }
        seen.insert(next)
        unread.removeFirst()
        return next
    }

    /// Every mention seen at once; the newest of them, to move the read point to.
    mutating func readAll() -> Int64? {
        guard let newest = unread.last else { return nil }
        seen.formUnion(unread)
        unread = []
        return newest
    }

    mutating func remove(_ timestamp: Int64) {
        unread.removeAll { $0 == timestamp }
    }

    /// The read point moved: what it passed is read.
    mutating func read(upTo timestamp: Int64) {
        unread.removeAll { $0 <= timestamp }
    }

    /// Whether a row counts as a mention of us: someone else's live row that names us.
    static func counts(_ message: TackyMessage) -> Bool {
        message.mentionsMe && !message.isOutgoing && !message.retracted
    }

    /// The mentions past `readPoint`, read from the store a page at a
    /// time, at most `pages` pages, stopping early once `wanted` (the chat
    /// list's `unread_mentions`) are found. Off the main actor: the pages
    /// are filtered where they are read.
    static func seek(
        after readPoint: Int64,
        wanted: Int?,
        read: @Sendable (_ after: Int64, _ limit: Int) async throws -> [TackyMessage]
    ) async -> [Int64] {
        var found: [Int64] = []
        var after = readPoint
        for _ in 0 ..< pages {
            guard let rows = try? await read(after, page) else { break }
            found += rows.filter(counts).map(\.timestamp)
            if let wanted, found.count >= wanted { break }
            guard rows.count >= page, let last = rows.map(\.timestamp).max(), last > after else { break }
            after = last
        }
        return found
    }
}
