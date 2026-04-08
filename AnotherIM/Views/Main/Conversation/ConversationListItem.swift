import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

// MARK: - List Item Protocol
protocol InfiniteListItem: Identifiable {
    var id: String { get }
}

// MARK: - Conversation List Item
enum ConversationListItem: Identifiable, Hashable {
    case dateHeader(id: String, date: Date)
    case message(id: String, conversation: Conversation, message: Message)

    var id: String {
        switch self {
        case .dateHeader(let id, _):
            return id

        case .message(let id, _, _):
            return id
        }
    }
}

extension ConversationListItem: InfiniteListItem {}

extension ConversationListItem {
    var message: Message? {
        switch self {
        case .message(_, _, let message):
            return message

        case .dateHeader:
            return nil
        }
    }

    var messageAnchor: MessageAnchor? {
        message?.anchor
    }
}

// MARK: - Row Model
struct ConversationMessageRowModel: Identifiable, Hashable {
    let id: String
    let message: Message
    let previousMessage: Message?
    let nextMessage: Message?
    let senderDisplayName: String
    let senderAvatarKey: String?

    func hasContentChanged(comparingTo other: ConversationMessageRowModel) -> Bool {
        message.body != other.message.body
            || message.status != other.message.status
            || message.encryption != other.message.encryption
            || previousMessage?.id != other.previousMessage?.id
            || nextMessage?.id != other.nextMessage?.id
            || senderDisplayName != other.senderDisplayName
            || senderAvatarKey != other.senderAvatarKey
    }
}

// MARK: - List Building
func rebuildListItems(
    messages: OrderedSet<Message>,
    conversation: Conversation?,
    currentUserJid _: String?,
    existingRowModels: [String: ConversationMessageRowModel]
) -> ([ConversationListItem], [String: ConversationMessageRowModel]) {
    guard let conversation, !messages.isEmpty else { return ([], [:]) }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .autoupdatingCurrent

    let sorted = messages.sorted { $0.ts < $1.ts }

    var result: [ConversationListItem] = []
    result.reserveCapacity(sorted.count + 8)

    var newRowModelsById: [String: ConversationMessageRowModel] = [:]
    newRowModelsById.reserveCapacity(sorted.count)

    var currentDay: Date?

    for (index, message) in sorted.enumerated() {
        let messageDate = dateFromServerTimestamp(message.ts)
        let day = calendar.startOfDay(for: messageDate)

        if currentDay != day {
            let id = "date-\(day.timeIntervalSince1970)"
            result.append(.dateHeader(id: id, date: day))
            currentDay = day
        }

        let id = "msg-\(message.id)"
        result.append(.message(id: id, conversation: conversation, message: message))

        let previousMessage: Message? = index > 0 ? sorted[index - 1] : nil
        let nextMessage: Message? = index < sorted.count - 1 ? sorted[index + 1] : nil

        let candidate = ConversationMessageRowModel(
            id: id,
            message: message,
            previousMessage: previousMessage,
            nextMessage: nextMessage,
            senderDisplayName: message.senderId,
            senderAvatarKey: message.senderId
        )

        if let existing = existingRowModels[id], !candidate.hasContentChanged(comparingTo: existing) {
            newRowModelsById[id] = existing
        } else {
            newRowModelsById[id] = candidate
        }
    }

    return (result, newRowModelsById)
}

func buildConversationListItems(
    _ messages: OrderedSet<Message>,
    conversation: Conversation?
) -> [ConversationListItem] {
    guard let conversation, !messages.isEmpty else { return [] }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .autoupdatingCurrent

    let sorted = messages.sorted { $0.ts < $1.ts }

    var result: [ConversationListItem] = []
    result.reserveCapacity(sorted.count + 8)

    var currentDay: Date?

    for message in sorted {
        let messageDate = dateFromServerTimestamp(message.ts)
        let day = calendar.startOfDay(for: messageDate)

        if currentDay != day {
            let id = "date-\(day.timeIntervalSince1970)"
            result.append(.dateHeader(id: id, date: day))
            currentDay = day
        }

        result.append(
            .message(
                id: "msg-\(message.id)",
                conversation: conversation,
                message: message
            )
        )
    }

    return result
}

// MARK: - Helpers
private func dateFromServerTimestamp(_ timestamp: Int64) -> Date {
    let seconds: TimeInterval = timestamp > 50_000_000_000
        ? TimeInterval(timestamp) / 1000.0
        : TimeInterval(timestamp)
    return Date(timeIntervalSince1970: seconds)
}
