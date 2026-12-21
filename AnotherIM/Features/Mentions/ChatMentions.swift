import Foundation

/// The rows of a group chat past the read point that name us and were not
/// jumped to yet this visit, oldest first: the @ button's count and its
/// jumps (anotherim-js state/mention-jump.ts). A plain value the chat's
/// model keeps; it never reads the store itself (`ChatMentions.seek`).
struct ChatMentions: Equatable {
    static var nextTitle: String { String(localized: "Chat.nextMention", defaultValue: "Next mention") }
    static var markReadTitle: String { String(localized: "Chat.mentions.markRead", defaultValue: "Mark all mentions as read") }

    /// A row that names us: its stamp orders it, its id names it to the backend.
    struct Row: Equatable, Sendable {
        let timestamp: Int64
        let id: String
        /// who wrote it, for `skip`
        var occupantID = ""
        var nick = ""

        init(timestamp: Int64, id: String) {
            self.timestamp = timestamp
            self.id = id
        }

        init(_ message: TackyMessage) {
            self.init(timestamp: message.timestamp, id: message.rowID)
            occupantID = message.occupantID
            nick = message.nick
        }
    }

    /// How far past the read point mentions are looked for: pages of rows, so many of them.
    static let page = 200
    static let pages = 5

    /// The rows left to jump to; those of people hidden in the room are held apart (anotherim-js `fromHidden`).
    private(set) var unread: [Int64] = []
    private var hidden: Set<Int64> = []
    private var seen: Set<Int64> = []
    /// by their stamps: the read point is moved by a row's id (libtacky 1.3)
    private var rows: [Int64: Row] = [:]

    var count: Int { unread.count }
    var isEmpty: Bool { unread.isEmpty }

    /// Takes the rows found that are past the read point and new to this
    /// visit; false when there was none.
    @discardableResult
    mutating func add(_ rows: [Row], after markedRead: Int64) -> Bool {
        let fresh = Set(rows.map(\.timestamp)).filter { $0 > markedRead && !seen.contains($0) && !unread.contains($0) && !hidden.contains($0) }
        guard !fresh.isEmpty else { return false }
        for row in rows where fresh.contains(row.timestamp) { self.rows[row.timestamp] = row }
        unread = (unread + fresh).sorted()
        return true
    }

    /// Holds apart the rows whose sender is hidden, and gives back those whose sender no longer is.
    mutating func skip(_ hides: (Row) -> Bool) {
        let all = (unread + hidden).sorted()
        hidden = Set(all.filter { rows[$0].map(hides) ?? false })
        unread = all.filter { !hidden.contains($0) }
    }

    /// The oldest mention not jumped to yet, seen from now on.
    mutating func next() -> Int64? {
        guard let next = unread.first else { return nil }
        seen.insert(next)
        unread.removeFirst()
        return next
    }

    /// Every mention seen at once; the newest of them, to move the read point to.
    mutating func readAll() -> Row? {
        guard let newest = unread.last else { return nil }
        seen.formUnion(unread)
        unread = []
        return Row(timestamp: newest, id: rows[newest]?.id ?? "")
    }

    mutating func remove(_ timestamp: Int64) {
        unread.removeAll { $0 == timestamp }
        hidden.remove(timestamp)
    }

    /// The read point moved: what it passed is read.
    mutating func read(upTo timestamp: Int64) {
        unread.removeAll { $0 <= timestamp }
        hidden = hidden.filter { $0 > timestamp }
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
    ) async -> [Row] {
        var found: [Row] = []
        var after = readPoint
        for _ in 0 ..< pages {
            guard let rows = try? await read(after, page) else { break }
            found += rows.filter(counts).map(Row.init)
            if let wanted, found.count >= wanted { break }
            guard rows.count >= page, let last = rows.map(\.timestamp).max(), last > after else { break }
            after = last
        }
        return found
    }
}
