import another_xmpp_swift
import Collections
import Foundation
struct IncrementalListBuilder {
    func build(
        messages: OrderedSet<Message>,
        conversation: Conversation?,
        existingRowsById: [String: ConversationMessageRowModel]
    ) -> ConversationPresentation {
        guard conversation != nil, !messages.isEmpty else { return .empty }
        let sortedMessages = messages.sorted(by: isMessageOrderedBefore(_:_:))
        return ConversationPresentation(
            items: buildItems(from: sortedMessages),
            rowsById: buildRows(from: sortedMessages, existingRowsById: existingRowsById)
        )
    }
    private func buildItems(from messages: [Message]) -> [ConversationListItem] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        var items: [ConversationListItem] = []
        var currentDay: Date?
        items.reserveCapacity(messages.count + 8)
        for message in messages {
            let day = calendar.startOfDay(for: dateFromServerTimestamp(message.ts))
            if currentDay != day {
                items.append(.dateHeader(id: "date-\(day.timeIntervalSince1970)", date: day))
                currentDay = day
            }
            items.append(.message(id: "msg-\(message.id)", anchor: message.anchor))
        }
        return items
    }
    private func buildRows(
        from messages: [Message],
        existingRowsById: [String: ConversationMessageRowModel]
    ) -> [String: ConversationMessageRowModel] {
        var rowsById: [String: ConversationMessageRowModel] = [:]
        rowsById.reserveCapacity(messages.count)
        for index in messages.indices {
            let message = messages[index]
            let id = "msg-\(message.id)"
            let candidate = ConversationMessageRowModel(
                id: id,
                message: message,
                previousMessage: index > 0 ? messages[index - 1] : nil,
                nextMessage: index < messages.count - 1 ? messages[index + 1] : nil,
                senderDisplayName: message.senderId
            )
            rowsById[id] = {
                guard let existing = existingRowsById[id], !candidate.hasContentChanged(comparedTo: existing) else {
                    return candidate
                }
                return existing
            }()
        }
        return rowsById
    }
}
private func isMessageOrderedBefore(_ lhs: Message, _ rhs: Message) -> Bool {
    lhs.ts == rhs.ts ? lhs.id < rhs.id : lhs.ts < rhs.ts
}
private func dateFromServerTimestamp(_ timestamp: Int64) -> Date {
    let seconds = timestamp > 50_000_000_000 ? TimeInterval(timestamp) / 1000.0 : TimeInterval(timestamp)
    return Date(timeIntervalSince1970: seconds)
}
