import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

// MARK: - Scroll view row wrapper
enum ConversationScreenRow: Identifiable, Equatable {
    enum RowID: Hashable {
        case day(Date)
        case messageId(MessageAnchor)
    }

    case daySeparator(ConversationDaySeparator)
    case message(Message)

    var id: RowID {
        switch self {
        case let .daySeparator(separator):
            return .day(separator.dayStart)

        case let .message(message):
            return .messageId(message.anchor)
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

extension ConversationScreenRow: TiledCellContent {
    typealias Item = ConversationScreenRow
    typealias StateValue = Void

    var item: Item {
        self
    }

    func body(context _: CellContext<StateValue>) -> some View {
        switch self {
        case .daySeparator(let separator):
            ConversationScreenRowViewDateSeparator(separator: separator)

        case .message(let message):
            ConversationScreenRowViewMessage(message: message)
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
}
