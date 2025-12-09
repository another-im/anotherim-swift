import another_xmpp_swift
import DifferenceKit
import UIKit

// MARK: - Cell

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

extension ConversationCell: Differentiable {
    var differenceIdentifier: Int {
        hashValue
    }

    func isContentEqual(to source: ConversationCell) -> Bool {
        self == source
    }
}
