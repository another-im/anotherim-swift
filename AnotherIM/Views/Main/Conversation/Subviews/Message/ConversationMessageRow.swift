import another_xmpp_swift
import SwiftUI

protocol MessageRow: View {
    var message: Message { get }
}

struct ConversationMessageRow: View, MessageRow {
    @Environment(\.router) var router

    let message: Message
    let bubblePosition: MessageBubblePosition

    private var bubbleBackground: Color {
        message.direction == .outbound ? Color.Material.Chat.outbound : Color.Material.Chat.inbound
    }

    init(
        message: Message,
        bubblePosition: MessageBubblePosition = .single
    ) {
        self.message = message
        self.bubblePosition = bubblePosition
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: UIConstants.smallSpacing) {
                if message.direction == .outbound {
                    Spacer()
                }

                if message.direction == .inbound {
                    if bubblePosition == .last {
                        SharedAvatarView(iconType: .charCircle("T"), iconSize: .extraSmall)
                    } else {
                        Spacer()
                            .frame(width: SharedListRowIconSize.extraSmall.size)
                    }
                }

                ConversationMessageContainer(
                    message: message,
                    bubblePosition: bubblePosition
                )
                    .background(bubbleBackground)
                    .clipShape(ConversationMessageBubble(direction: message.direction, position: bubblePosition))
                    .contentShape(ContentShapeKinds.contextMenuPreview, ConversationMessageBubble(direction: message.direction, position: bubblePosition))
                    .contextMenu {
                        Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
                            UIPasteboard.general.string = message.body
                            router.showStatusToast(
                                .normal(
                                    iconName: "document.on.document",
                                    title: L10n.Chat.Message.Status.copied
                                )
                            )
                        }
                    }

                if message.direction == .inbound {
                    Spacer()
                }
            }
            .padding(.horizontal, UIConstants.smallPadding)
            .padding(.bottom, bubblePosition == .last ? 4 : 0)
        }
    }
}

struct ConversationMessageBubble: Shape {
    let direction: Message.Direction
    let position: MessageBubblePosition

    func path(in rect: CGRect) -> Path {
        let map: [Message.Direction: [MessageBubblePosition: UIRectCorner]] = [
            .outbound: [
                .single:
                    [.topLeft, .topRight, .bottomLeft],
                .first:
                    [.topLeft, .topRight, .bottomLeft],
                .middle:
                    [.topLeft, .topRight, .bottomLeft],
                .last:
                    [.topLeft, .bottomLeft, .bottomRight]
            ],
            .inbound: [
                .single:
                    [.topLeft, .topRight, .bottomRight],
                .first:
                    [.topLeft, .topRight, .bottomRight],
                .middle:
                    [.topLeft, .topRight, .bottomRight],
                .last:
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
