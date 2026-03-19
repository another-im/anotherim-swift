import SwiftUI
import another_xmpp_swift

struct ConversationMessageBubble: Shape {
    let direction: Message.Direction
    let position: MessageBubblePosition

    func path(in rect: CGRect) -> Path {
        let map: [Message.Direction: [MessageBubblePosition: UIRectCorner]] = [
            .outbound: [
                .normal:
                    [.topLeft, .topRight, .bottomLeft],
                .singleInGroup:
                    [.topLeft, .topRight, .bottomLeft],
                .firstInGroup:
                    [.topLeft, .topRight, .bottomLeft],
                .middleInGroup:
                    [.topLeft, .topRight, .bottomLeft],
                .lastInGroup:
                    [.topLeft, .bottomLeft, .bottomRight]
            ],
            .inbound: [
                .normal:
                    [.topLeft, .topRight, .bottomRight],
                .singleInGroup:
                    [.topLeft, .topRight, .bottomRight],
                .firstInGroup:
                    [.topLeft, .topRight, .bottomRight],
                .middleInGroup:
                    [.topLeft, .topRight, .bottomRight],
                .lastInGroup:
                    [.topRight, .bottomRight, .bottomLeft]
            ]
        ]

        let corners = map[direction]?[position] ?? .allCorners

        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(
                width: UIConstants.defaultCornerRadius,
                height: UIConstants.defaultCornerRadius
            )
        )
        return Path(path.cgPath)
    }
}

extension ConversationMessageBubble {
    var background: AnyShapeStyle {
        switch direction {
        case .inbound:
            AnyShapeStyle(
                Color.Material.Chat.inbound
            )

        case .outbound:
            AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.Material.Chat.outboundStartGradient,
                        Color.Material.Chat.outboundEndGradient
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }
}
