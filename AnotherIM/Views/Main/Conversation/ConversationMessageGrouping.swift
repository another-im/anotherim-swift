import another_xmpp_swift

enum BubbleTail {
    case none
    case leading
    case trailing
}

struct ConversationMessageGrouping {
    let isOwnMessage: Bool
    let showAvatar: Bool
    let showSenderName: Bool
    let bubbleTail: BubbleTail

    init(
        message: Message,
        previousMessage: Message?,
        nextMessage: Message?,
        isGroupChat: Bool
    ) {
        let sameAuthorAsPrevious = Self.sameAuthor(
            lhs: previousMessage,
            rhs: message
        )
        let sameAuthorAsNext = Self.sameAuthor(
            lhs: nextMessage,
            rhs: message
        )
        let isOwnMessage = message.direction == .outbound

        self.isOwnMessage = isOwnMessage
        showAvatar = isGroupChat && !isOwnMessage && !sameAuthorAsNext
        showSenderName = isGroupChat && !isOwnMessage && !sameAuthorAsPrevious
        bubbleTail = sameAuthorAsNext ? .none : (isOwnMessage ? .trailing : .leading)
    }

    private static func sameAuthor(lhs: Message?, rhs: Message) -> Bool {
        guard let lhs else { return false }
        return lhs.direction == rhs.direction && lhs.senderId == rhs.senderId
    }
}
