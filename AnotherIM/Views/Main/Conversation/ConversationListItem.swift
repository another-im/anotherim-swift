import another_xmpp_swift
import Foundation
enum ConversationListItem: Identifiable, Hashable {
    case dateHeader(id: String, date: Date)
    case message(id: String, anchor: MessageAnchor)
    var id: String {
        switch self {
        case .dateHeader(let id, _), .message(let id, _):
            return id
        }
    }
    var messageAnchor: MessageAnchor? {
        guard case .message(_, let anchor) = self else { return nil }
        return anchor
    }
}
struct ConversationMessageRowModel: Identifiable, Hashable {
    let id: String
    let message: Message
    let previousMessage: Message?
    let nextMessage: Message?
    let senderDisplayName: String

    func hasContentChanged(comparedTo other: Self) -> Bool {
        message.body != other.message.body
            || message.status != other.message.status
            || message.encryption != other.message.encryption
            || previousMessage?.id != other.previousMessage?.id
            || nextMessage?.id != other.nextMessage?.id
            || senderDisplayName != other.senderDisplayName
    }
}
struct ConversationPresentation {
    let items: [ConversationListItem]
    let rowsById: [String: ConversationMessageRowModel]
    static let empty = ConversationPresentation(items: [], rowsById: [:])
}
