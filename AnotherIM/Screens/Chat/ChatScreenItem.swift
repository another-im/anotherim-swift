import ChatLayout
import Foundation

// MARK: - Item
/// One row of the chat's list: a message (a `TackyMessage` keyed by its
/// microsecond stamp), a day's run of OMEMO messages this device could not
/// read, or a day separator.
enum ChatScreenItem: Identifiable, Equatable, Sendable {
    case message(ChatMessageContainerItem)
    case unreadableRun(ChatUnreadableRunItem)
    case daySeparator(ChatDaySeparatorItem)

    var id: String {
        switch self {
        case .message(let container):
            return ChatScreenItem.messageID(container.message.timestamp)

        case .unreadableRun(let run):
            return ChatScreenItem.messageID(run.message.timestamp)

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

        case .unreadableRun, .daySeparator:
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
        /// Pinned by this account (chats pin_message), here or on another device.
        var isPinned = false
        /// The same author's row runs on from the one before (the spacing between them is the layout's).
        var joinsPrevious = false
    }

    let message: TackyMessage
    let config: Config
}

// MARK: - Unreadable run
/// libtacky's run row (`unreadable: run`, content `unreadable`): the OMEMO
/// messages of one chat and day that this device could not read, counted
/// instead of stored one by one.
struct ChatUnreadableRunItem: Equatable, Sendable {
    let message: TackyMessage

    /// How many messages of the day could not be read here.
    var count: Int { message.content?.count ?? 0 }
    /// How many of `count` were encrypted for this device and would not decrypt.
    var crypto: Int { message.content?.crypto ?? 0 }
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
