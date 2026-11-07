import AnotherModels
import Foundation

/// A row of the transcript: one message, with what stands above it. The
/// day's header and "New messages" belong to the message under them, so
/// every row's id is a message's: a page of the same day arriving above
/// moves no header row (the scroll keeps its place by the top row's id, and
/// a header that moved took the reader a page up with it).
public struct TranscriptRow: Identifiable, Equatable, Sendable {
    public enum Item: Equatable, Sendable {
        case message(MessageRow)
        /// Centred, not a bubble: a notice, a call, unreadable messages.
        case event(MessageItem)
        /// Notices one after another with nothing between them (key changes,
        /// joins), folded into "N events" that opens in place, as Signal's
        /// "3 updates in the group".
        case notices([MessageItem])
    }

    /// The day's header above, on its first message.
    public var day: Date?
    /// "New messages" above, on the first one not read when the chat opened.
    public var unreadAbove: Bool
    public var item: Item

    /// The row's message; of folded notices the newest, so a page of older
    /// ones arriving above joins the fold without changing its id.
    public var message: MessageItem {
        switch item {
        case .message(let row): row.message
        case .event(let message): message
        case .notices(let notices): notices[notices.count - 1]
        }
    }

    /// Every message the row stands for.
    public var messages: [MessageItem] {
        if case .notices(let notices) = item { return notices }
        return [message]
    }

    public var id: String { message.id }
}

/// A bubble and what it knows about its neighbours.
public struct MessageRow: Equatable, Sendable {
    public var message: MessageItem
    /// First and last of a run of one author's messages: their outer corners are round.
    public var isFirst: Bool
    public var isLast: Bool
    /// A room's sender name, over the first of a run.
    public var showsName: Bool
    /// A room's sender picture, beside the last of a run; the others keep its place.
    public var showsAvatar: Bool
    public var reservesAvatar: Bool
}

/// The window's messages (oldest first) as rows: a header where the day
/// changes, "New messages" over the first unread, and runs: one author's
/// messages less than five minutes apart join, with the name over the first
/// and the picture beside the last (Signal's rule). Notices in a row of the
/// same day fold into one.
public enum TranscriptLayout {
    public static let runGap: TimeInterval = 5 * 60

    public static func rows(
        _ messages: [MessageItem], inRoom: Bool, unreadAfter: Int64? = nil, calendar: Calendar = .autoupdatingCurrent
    ) -> [TranscriptRow] {
        var rows: [TranscriptRow] = []
        rows.reserveCapacity(messages.count)
        // The first message of someone else's newer than what we had read.
        let unreadIndex = unreadAfter.flatMap { mark in messages.firstIndex { $0.key > mark && !$0.sender.isMe } }
        for (index, message) in messages.enumerated() {
            let previous = index > 0 ? messages[index - 1] : nil
            let next = index + 1 < messages.count ? messages[index + 1] : nil
            let newDay = previous.map { !calendar.isDate($0.date, inSameDayAs: message.date) } ?? true
            let day = newDay ? calendar.startOfDay(for: message.date) : nil
            if isEvent(message) {
                if case .notice = message.kind, day == nil, index != unreadIndex, let last = rows.last, case .notice = last.message.kind {
                    rows[rows.count - 1].item = .notices(last.messages + [message])
                    continue
                }
                rows.append(TranscriptRow(day: day, unreadAbove: index == unreadIndex, item: .event(message)))
                continue
            }
            let joinsPrevious = index != unreadIndex && (previous.map { joins($0, message, calendar: calendar) } ?? false)
            let joinsNext = index + 1 != unreadIndex && (next.map { joins(message, $0, calendar: calendar) } ?? false)
            let others = inRoom && !message.sender.isMe
            rows.append(TranscriptRow(day: day, unreadAbove: index == unreadIndex, item: .message(MessageRow(
                message: message,
                isFirst: !joinsPrevious,
                isLast: !joinsNext,
                showsName: others && !joinsPrevious,
                showsAvatar: others && !joinsNext,
                reservesAvatar: others
            ))))
        }
        return rows
    }

    /// Drawn in the middle rather than as someone's bubble.
    public static func isEvent(_ message: MessageItem) -> Bool {
        switch message.kind {
        case .notice, .unreadable, .call: true
        default: false
        }
    }

    /// Two neighbours run together: one author, the same day, close in time,
    /// and neither drawn in the middle. A break before "New messages" is
    /// left to the divider.
    static func joins(_ lhs: MessageItem, _ rhs: MessageItem, calendar: Calendar) -> Bool {
        guard !isEvent(lhs), !isEvent(rhs) else { return false }
        guard author(lhs) == author(rhs) else { return false }
        guard calendar.isDate(lhs.date, inSameDayAs: rhs.date) else { return false }
        return rhs.date.timeIntervalSince(lhs.date) < runGap
    }

    /// Who wrote a row: us, else the sender's address (a room's `room/nick` or real JID).
    static func author(_ message: MessageItem) -> String {
        message.sender.isMe ? "" : message.sender.jid + "\u{0}" + message.sender.name
    }
}
