import ChatLayout
import Foundation

// MARK: - Item
enum ChatScreenItem: Identifiable, Equatable, @unchecked Sendable {
    case message(ChatMessageContainerItem)
    case pendingAttachment(ChatPendingAttachmentItem)
    case daySeparator(ChatDaySeparatorItem)

    var id: String {
        switch self {
        case .message(let container):
            return container.message.localID

        case .pendingAttachment(let item):
            return "pending-attachment:\(item.send.localID)"

        case .daySeparator(let separator):
            return separator.id
        }
    }

    var message: MessageSnapshot? {
        guard case .message(let container) = self else { return nil }
        return container.message
    }
}

extension ChatScreenItem: ScrollEngineItemAlignment {
    var alignment: ChatItemAlignment {
        switch self {
        case .message(let container):
            return container.message.direction == .outbound ? .trailing : .leading

        case .pendingAttachment:
            return .trailing

        case .daySeparator:
            return .fullWidth
        }
    }
}

// MARK: - Message container
struct ChatMessageContainerItem: Equatable {
    struct Config: Equatable {
        let senderDisplayName: String
        let showsSenderName: Bool
        let showsAvatar: Bool
        let reservesAvatarSpace: Bool
    }

    let message: MessageSnapshot
    let config: Config
}

struct ChatPendingAttachmentItem: Equatable {
    let send: AttachmentSendPresentation
}

// MARK: - Day separator
struct ChatDaySeparatorItem: Identifiable, Equatable {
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
