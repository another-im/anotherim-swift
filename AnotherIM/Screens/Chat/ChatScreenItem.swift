import Foundation

// MARK: - Item
/// One row of the chat's list: a message (a `TackyMessage` keyed by its
/// microsecond stamp), a day's run of OMEMO messages this device could not
/// read, a notice libtacky wrote into the chat, a day separator, or the line
/// over what was unread when the chat was opened.
enum ChatScreenItem: Identifiable, Equatable, Sendable {
    case message(ChatMessageContainerItem)
    case unreadableRun(ChatUnreadableRunItem)
    case notice(ChatNoticeItem)
    case daySeparator(ChatDaySeparatorItem)
    case newMessages

    static let newMessagesID = "new-messages"

    var id: String {
        switch self {
        case .message(let container):
            return ChatScreenItem.messageID(container.message.timestamp)

        case .unreadableRun(let run):
            return ChatScreenItem.messageID(run.message.timestamp)

        case .notice(let notice):
            return ChatScreenItem.messageID(notice.message.timestamp)

        case .daySeparator(let separator):
            return separator.id

        case .newMessages:
            return ChatScreenItem.newMessagesID
        }
    }

    var message: TackyMessage? {
        guard case .message(let container) = self else { return nil }
        return container.message
    }

    /// The stamp of the message a row draws; `nil` for a day separator.
    var rowTimestamp: Int64? {
        switch self {
        case .message(let container): return container.message.timestamp
        case .unreadableRun(let run): return run.message.timestamp
        case .notice(let notice): return notice.message.timestamp
        case .daySeparator, .newMessages: return nil
        }
    }

    /// The list id of a message row, for scroll commands.
    static func messageID(_ timestamp: Int64) -> String {
        "m:\(timestamp)"
    }
}

extension ChatScreenItem: ScrollEngineRow {
    /// Rows of a kind are about one height until measured: a day separator
    /// is always the same, a message is as tall as the ones before it.
    var estimateClass: Int {
        switch self {
        case .message: return 0
        case .daySeparator: return 1
        case .notice: return 2
        case .unreadableRun: return 3
        case .newMessages: return 4
        }
    }

    var isPassedOver: Bool {
        switch self {
        case .daySeparator, .newMessages: return true
        case .message, .unreadableRun, .notice: return false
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
        /// Pinned for this account (`ChatRowMarks`, ChatPins.swift).
        var isPinned = false
        /// The check circle of selection mode (`ChatRowMarks`, ChatSelection.swift).
        var selection: ChatRowSelection = .off
        /// The newest of our rows the peer has read, which wears a 1:1
        /// chat's one eye (`ChatRowMarks`, message-row.ts `readHere`); a room has none.
        var isReadHere = false
        /// Who in a room read this row of ours: its read pair's words and
        /// its menu's views (`ChatRowMarks`, ChatReaders.swift).
        var readBy: ChatReadBy = .none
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

// MARK: - Notice
/// A notice libtacky wrote into the chat, a fact about it rather than
/// something said: `omemo_session` (libtacky 1.0.0-beta4), an OMEMO 0.3
/// session started with a device where OMEMO 2 was possible, and since
/// libtacky 1.2.23 a contact request and its answer (`subscription_*`).
struct ChatNoticeItem: Equatable, Sendable {
    let message: TackyMessage

    /// libtacky's line for it, in English.
    var text: String { message.content?.body ?? "" }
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
