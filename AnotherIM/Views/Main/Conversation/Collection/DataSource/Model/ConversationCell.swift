import UIKit
import another_xmpp_swift
import DifferenceKit

// MARK: - Cell

enum ConversationCell: Hashable {
    case message(Message)
    case dateHeader(Date)

    var alignment: ChatItemAlignment {
        switch self {
        case let .message(message):
            message.direction == .inbound ? .leading : .trailing

        case .dateHeader:
            .center
        }
    }
}

extension ConversationCell: Differentiable {
    public var differenceIdentifier: Int {
        hashValue
    }

    public func isContentEqual(to source: ConversationCell) -> Bool {
        self == source
    }
}
