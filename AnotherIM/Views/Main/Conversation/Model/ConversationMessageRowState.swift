import another_xmpp_swift
import CoreGraphics
import Foundation

struct ConversationMessageRowState: Identifiable, Equatable {
    let id: RowId
    let row: MessageRowPlan
    let messageId: String
    let senderId: String
    let date: Date

    let text: String?
    let oobUrl: String?
    let attachmentId: String?

    let status: Message.Status
    let isIncoming: Bool
    let isEdited: Bool
    let isRetracted: Bool
    let isEncrypted: Bool

    let showsAvatar: Bool
    let showsSenderName: Bool

    let isSelected: Bool
    let isHighlighted: Bool
    let swipeOffset: CGFloat
    let isSwipeOpen: Bool

    var avatarKey: String {
        senderId
    }

    init(
        row: MessageRowPlan,
        message: Message,
        isSelected: Bool,
        isHighlighted: Bool,
        swipeOffset: CGFloat = 0,
        isSwipeOpen: Bool = false
    ) {
        id = row.id
        self.row = row
        messageId = message.id
        senderId = message.senderId
        date = message.date
        text = message.body
        oobUrl = message.oobUrl
        attachmentId = message.attachment?.id
        status = message.status
        isIncoming = message.direction == .inbound
        isEdited = message.edited
        isRetracted = message.retracted
        isEncrypted = message.encryption != .none
        showsAvatar = row.showsAvatar
        showsSenderName = row.showsSenderName
        self.isSelected = isSelected
        self.isHighlighted = isHighlighted
        self.swipeOffset = swipeOffset
        self.isSwipeOpen = isSwipeOpen
    }
}
