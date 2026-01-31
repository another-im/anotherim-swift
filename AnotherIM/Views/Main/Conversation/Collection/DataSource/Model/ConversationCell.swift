import another_xmpp_swift
import UIKit

enum ConversationCell: Hashable {
    case message(Message)
    case messageGroup([Message])
    case dateHeader(Date)

    var alignment: ChatItemAlignment {
        switch self {
        case let .message(message):
            message.direction == .inbound ? .leading : .trailing

        case let .messageGroup(messages):
            messages.first?.direction == .inbound ? .leading : .trailing

        case .dateHeader:
            .center
        }
    }
}

// MARK: - DiffableModel

extension ConversationCell: DiffableModel {
    typealias DiffID = AnyHashable

    var diffID: AnyHashable {
        switch self {
        case let .message(message):
            return AnyHashable(message.id)

        case let .messageGroup(messages):
            guard
                let firstId = messages.first?.id,
                let lastId = messages.last?.id
            else {
                return AnyHashable([messages.hashValue])
            }
            return AnyHashable([firstId, lastId])

        case let .dateHeader(date):
            return AnyHashable(date.timeIntervalSince1970)
        }
    }

    func isContentEqual(to other: ConversationCell) -> Bool {
        self == other
    }
}
