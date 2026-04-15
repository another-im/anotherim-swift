import another_xmpp_swift
import Foundation

public typealias RowId = String

public enum ConversationRowPlan: Identifiable, Equatable, Sendable {
    case daySeparator(DaySeparatorRowPlan)
    case message(MessageRowPlan)

    public var id: RowId {
        switch self {
        case .daySeparator(let separator):
            return separator.id

        case .message(let message):
            return message.id
        }
    }
}

public struct DaySeparatorRowPlan: Equatable, Sendable {
    public let id: RowId
    public let date: Date
    public let title: String

    public init(id: RowId, date: Date, title: String) {
        self.id = id
        self.date = date
        self.title = title
    }
}

public struct MessageRowPlan: Equatable, Sendable {
    public let id: RowId
    public let messageAnchor: MessageAnchor
    public let alignment: MessageRowAlignment
    public let groupPosition: MessageGroupPosition
    public let sectionPosition: MessageSectionPosition
    public let showsAvatar: Bool
    public let showsSenderName: Bool

    public init(
        id: RowId,
        messageAnchor: MessageAnchor,
        alignment: MessageRowAlignment,
        groupPosition: MessageGroupPosition,
        sectionPosition: MessageSectionPosition,
        showsAvatar: Bool,
        showsSenderName: Bool
    ) {
        self.id = id
        self.messageAnchor = messageAnchor
        self.alignment = alignment
        self.groupPosition = groupPosition
        self.sectionPosition = sectionPosition
        self.showsAvatar = showsAvatar
        self.showsSenderName = showsSenderName
    }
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
