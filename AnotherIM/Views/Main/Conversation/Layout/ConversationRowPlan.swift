import another_xmpp_swift
import Foundation

typealias RowId = String

enum ConversationRowPlan: Identifiable, Equatable {
    case daySeparator(DaySeparatorRowPlan)
    case message(MessageRowPlan)

    var id: RowId {
        switch self {
        case .daySeparator(let separator):
            return separator.id

        case .message(let message):
            return message.id
        }
    }
}

struct DaySeparatorRowPlan: Equatable {
    let id: RowId
    let date: Date
    let title: String
}

struct MessageRowPlan: Equatable {
    let id: RowId
    let messageAnchor: MessageAnchor
    let alignment: MessageRowAlignment
    let groupPosition: MessageGroupPosition
    let sectionPosition: MessageSectionPosition
    let showsAvatar: Bool
    let showsSenderName: Bool
}

public enum MessageRowAlignment: Equatable, Sendable {
    case leading
    case trailing
}

public enum MessageGroupPosition: Equatable, Sendable {
    case single
    case first
    case middle
    case last
}

public enum MessageSectionPosition: Equatable, Sendable {
    case single
    case first
    case middle
    case last
}
