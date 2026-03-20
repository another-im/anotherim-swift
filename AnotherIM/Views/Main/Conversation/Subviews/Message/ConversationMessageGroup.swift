import SwiftUI
import another_xmpp_swift

enum MessageBubblePosition {
    case firstInGroup
    case middleInGroup
    case lastInGroup
    case singleInGroup
    case normal
}

struct ConversationMessageGroup: View {
    @Environment(\.router) var router

    let conversation: Conversation
    let messages: [Message]

    var body: some View {
        VStack(spacing: UIConstants.smallSpacing) {
            Group {
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    ConversationMessageRow(
                        message: message,
                        bubblePosition: bubblePosition(at: index)
                    )
                }
            }
        }
    }

    private func bubblePosition(at index: Int) -> MessageBubblePosition {
        guard conversation.type == .group else { return .normal }
        let currentMessage = messages[index]

        let isSameSenderAsPrevious = index > 0 && messages[index - 1].direction == currentMessage.direction
        let isSameSenderAsNext = index < messages.count - 1 && messages[index + 1].direction == currentMessage.direction

        switch (isSameSenderAsPrevious, isSameSenderAsNext) {
        case (false, false):
            return .singleInGroup

        case (false, true):
            return .firstInGroup

        case (true, true):
            return .middleInGroup

        case (true, false):
            return .lastInGroup
        }
    }
}
