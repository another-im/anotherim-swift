import another_xmpp_swift
import UIKit

enum ConversationCell: Hashable {
    case messages(type: ConversationType, [Message])
    case dateHeader(Date)
}

// MARK: - DiffableModel

extension ConversationCell: DiffableModel {
    typealias DiffID = AnyHashable

    var diffID: AnyHashable {
        switch self {
        case let .messages(_, messages):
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
