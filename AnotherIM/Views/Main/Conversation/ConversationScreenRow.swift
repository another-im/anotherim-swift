import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

// MARK: - Scroll view row wrapper
enum ConversationScreenRow: Identifiable, Equatable {
    case daySeparator(ConversationDaySeparator)
    case message(Message)

    var id: MessageAnchor {
        switch self {
        case let .daySeparator(separator):
            return separator.anchor

        case let .message(message):
            return message.anchor
        }
    }

    var messageValue: Message? {
        switch self {
        case .daySeparator:
            return nil

        case let .message(message):
            return message
        }
    }
}

extension ConversationScreenRow: @MainActor TiledCellContent {
    typealias Item = ConversationScreenRow
    typealias StateValue = ConversationScreenRowViewMessageModel

    var item: Item {
        self
    }

    @MainActor func body(context: CellContext<StateValue>) -> some View {
        switch self {
        case .daySeparator(let separator):
            ConversationScreenRowViewDateSeparator(separator: separator)

        case let .message(message):
            ConversationScreenRowViewMessage(
                message: message,
                model: context.state.value,
                senderDisplayName: "jid? name?",
                showsSenderName: true,
                showsAvatar: true,
                reservesAvatarSpace: true
            )
        }
    }
}

// MARK: - Date separator model
struct ConversationDaySeparator: Identifiable, Equatable, Hashable {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = .current
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    let dayStart: Date

    var id: Date {
        dayStart
    }

    var title: String {
        if Calendar.current.isDateInToday(dayStart) {
            return L10n.Chat.Date.today
        }

        if Calendar.current.isDateInYesterday(dayStart) {
            return L10n.Chat.Date.yesterday
        }

        return ConversationDaySeparator.formatter.string(from: dayStart)
    }

    /// fake anchor
    var anchor: MessageAnchor {
        .init(time: Int64(dayStart.timeIntervalSince1970), msgId: title)
    }
}

// MARK: - For keeping visible item mechanism
extension ConversationScreenRow: TiledAnchorEligible {
    var tiledAnchorEligibility: TiledAnchorEligibility {
        switch self {
        case .daySeparator:
            return .notEligible

        case .message(let message):
            return .eligible(AnyHashable(message.anchor))
        }
    }
}
