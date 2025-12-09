import SwiftUI
import another_xmpp_swift

protocol MessageGroupRow: View {
    var group: [Message] { get }
}

enum MessageBubblePosition {
    case first
    case middle
    case last
    case single
}

struct ConversationMessageGroup: View, MessageGroupRow {
    @Environment(\.router) var router

    let group: [Message]

    var body: some View {
        VStack(spacing: UIConstants.smallSpacing) {
            Group {
                ForEach(Array(group.enumerated()), id: \.element.id) { index, message in
                    ConversationMessageRow(
                        message: message,
                        bubblePosition: bubblePosition(at: index)
                    )
                }
            }
        }
    }

    private func bubblePosition(at index: Int) -> MessageBubblePosition {
        let currentMessage = group[index]

        let isSameSenderAsPrevious = index > 0 && group[index - 1].direction == currentMessage.direction
        let isSameSenderAsNext = index < group.count - 1 && group[index + 1].direction == currentMessage.direction

        switch (isSameSenderAsPrevious, isSameSenderAsNext) {
        case (false, false):
            return .single

        case (false, true):
            return .first

        case (true, true):
            return .middle

        case (true, false):
            return .last
        }
    }
}
