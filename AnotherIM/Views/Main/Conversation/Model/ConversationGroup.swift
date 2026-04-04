import another_xmpp_swift
import Collections
import Foundation

enum ConversationGroup: Identifiable, Hashable {
    case messageGroup(id: String, conversation: Conversation, messages: [Message])
    case dateHeader(id: String, date: Date)

    var id: String {
        switch self {
        case .messageGroup(let id, _, _):
            return id

        case .dateHeader(let id, _):
            return id
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: ConversationGroup, rhs: ConversationGroup) -> Bool {
        lhs.id == rhs.id
    }
}

extension ConversationGroup: InfiniteListItem {}

func groupMessagesIntoConversationGroups(
    _ messages: OrderedSet<Message>,
    conversation: Conversation?
) -> [ConversationGroup] {
    guard let conversation, !messages.isEmpty else { return [] }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .autoupdatingCurrent

    let sorted = messages.sorted { $0.ts < $1.ts }

    var result: [ConversationGroup] = []
    result.reserveCapacity(sorted.count + 8)

    var currentDay: Date?
    var currentSender: String?
    var bufferedGroup: [Message] = []

    func flushGroupIfNeeded() {
        guard
            let firstMessage = bufferedGroup.first,
            let lastMessage = bufferedGroup.last
        else { return }

        let id = "msg-\(firstMessage.id)-\(lastMessage.id)"
        result.append(.messageGroup(id: id, conversation: conversation, messages: bufferedGroup))
        bufferedGroup.removeAll(keepingCapacity: true)
    }

    for message in sorted {
        let messageDate = dateFromServerTimestamp(message.ts)
        let day = calendar.startOfDay(for: messageDate)

        if currentDay != day {
            flushGroupIfNeeded()
            let id = "date-\(day.timeIntervalSince1970)"
            result.append(.dateHeader(id: id, date: day))
            currentDay = day
            currentSender = nil
        }

        if currentSender == message.from {
            bufferedGroup.append(message)
        } else {
            flushGroupIfNeeded()
            currentSender = message.from
            bufferedGroup = [message]
        }
    }
    flushGroupIfNeeded()

    return result
}

private func dateFromServerTimestamp(_ timestamp: Int64) -> Date {
    let seconds: TimeInterval = timestamp > 50_000_000_000
        ? TimeInterval(timestamp) / 1000.0
        : TimeInterval(timestamp)
    return Date(timeIntervalSince1970: seconds)
}
