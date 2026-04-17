import another_xmpp_swift
import ChatLayout
import DifferenceKit
import Foundation
import SwiftUI

// MARK: Item - a universal type for using with ChatLayout
enum ConversationScreenItem: Identifiable, Equatable {
    case message(ConversationMessageContainerItem)
    case daySeparator(ConversationDaySeparatorItem)

    var id: String {
        switch self {
        case .message(let container):
            return container.message.id

        case .daySeparator(let item):
            return item.id
        }
    }

    var ts: Int64 {
        switch self {
        case .message(let container):
            return container.message.timestamp

        case .daySeparator(let separator):
            return separator.ts
        }
    }

    var body: some View {
        switch self {
        case .message(let container):
            // ConversationMessageView(item: item)
            VStack {
                Text(container.message.body ?? "?????")
            }
            .padding()
            .background { Color.blue.opacity(0.2) }
            .padding()

        case .daySeparator(let separator):
            // ConversationDaySeparatorView(item: item)
            VStack {
                Text(separator.title)
            }
            .padding()
            .background { Color.blue.opacity(0.2) }
            .padding()
        }
    }
}

extension ConversationScreenItem: Differentiable {
    var differenceIdentifier: String {
        id
    }

    func isContentEqual(to source: ConversationScreenItem) -> Bool {
        self == source
    }
}

extension ConversationScreenItem: ScrollEngineItemAlignment {
    var alignment: ChatLayout.ChatItemAlignment {
        switch self {
        case .message(let container):
            return container.message.direction == .outbound ? .trailing : .leading

        case .daySeparator:
            return .fullWidth
        }
    }
}

// MARK: - Container - wraps message with some additional info
struct ConversationMessageContainerItem: Equatable {
    struct Config: Equatable {
        let some = 1
    }

    let message: Message
    let config: Config
}

// MARK: - Day separator
struct ConversationDaySeparatorItem: Identifiable, Equatable {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = .current
        // formatter.dateFormat = "dd.MM.yyyy"
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    let id: String
    let ts: Int64
    let title: String

    // var title: String {
    //     if Calendar.current.isDateInToday(dayStart) {
    //         return L10n.Chat.Date.today
    //     }
    //
    //     if Calendar.current.isDateInYesterday(dayStart) {
    //         return L10n.Chat.Date.yesterday
    //     }
    //
    //     return ConversationDaySeparator.formatter.string(from: dayStart)
    // }
    //
    // /// fake anchor
    // var anchor: MessageAnchor {
    //     .init(time: Int64(dayStart.timeIntervalSince1970), msgId: title)
    // }
}
