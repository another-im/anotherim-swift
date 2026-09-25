import ChatLayout
import Foundation

// MARK: - Item
/// One row of the chat's list: a message (a `TackyMessage` keyed by its
/// microsecond stamp) or a day separator.
enum ChatScreenItem: Identifiable, Equatable, Sendable {
    case message(ChatMessageContainerItem)
    case daySeparator(ChatDaySeparatorItem)

    var id: String {
        switch self {
        case .message(let container):
            return ChatScreenItem.messageID(container.message.timestamp)

        case .daySeparator(let separator):
            return separator.id
        }
    }

    var message: TackyMessage? {
        guard case .message(let container) = self else { return nil }
        return container.message
    }

    /// The list id of a message row, for scroll commands.
    static func messageID(_ timestamp: Int64) -> String {
        "m:\(timestamp)"
    }
}

extension ChatScreenItem: ScrollEngineItemAlignment {
    var alignment: ChatItemAlignment {
        switch self {
        case .message(let container):
            return container.message.isOutgoing ? .trailing : .leading

        case .daySeparator:
            return .fullWidth
        }
    }
}

// MARK: - Message container
struct ChatMessageContainerItem: Equatable, Sendable {
    struct Config: Equatable, Sendable {
        let senderDisplayName: String
        let showsSenderName: Bool
        let showsAvatar: Bool
        let reservesAvatarSpace: Bool
        /// The row a jump landed on, tinted until the fade.
        let isHighlighted: Bool
    }

    let message: TackyMessage
    let config: Config
}

// MARK: - Day separator
struct ChatDaySeparatorItem: Identifiable, Equatable, Sendable {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.doesRelativeDateFormatting = true
        formatter.locale = .current
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter
    }()

    let id: String
    let timestamp: Date

    var title: String {
        if Calendar.current.isDateInToday(timestamp) {
            return String(localized: .chatDateToday)
        }
        if Calendar.current.isDateInYesterday(timestamp) {
            return String(localized: .chatDateYesterday)
        }
        return ChatDaySeparatorItem.formatter.string(from: timestamp)
    }
}
