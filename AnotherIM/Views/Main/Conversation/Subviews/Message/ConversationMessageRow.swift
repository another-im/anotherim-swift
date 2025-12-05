import another_xmpp_swift
import Foundation
import SwiftUI

protocol MessageRow: View {
    var message: Message { get }
}

struct ConversationMessageRow: View, MessageRow {
    @Environment(\.router) var router

    let message: Message

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: UIConstants.defaultSpacing) {
                if message.direction == .outbound {
                    Spacer()
                }

                if message.direction == .inbound {
                    SharedAvatarView(iconType: .charCircle("T"), iconSize: .extraSmall)
                }

                ConversationMessageContainer(message: message)
                    .background(message.direction == .outbound ? Color.Material.Chat.outbound : Color.Material.Chat.inbound)
                    .clipShape(ConversationMessageBubble(direction: message.direction))
                    .contentShape(ContentShapeKinds.contextMenuPreview, ConversationMessageBubble(direction: message.direction))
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
        }
    }
}

struct ConversationMessageBubble: Shape {
    let direction: Message.Direction

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: direction == .outbound ? [.topRight, .topLeft, .bottomLeft] : [.topRight, .topLeft, .bottomRight],
            cornerRadii: CGSize(width: UIConstants.defaultCornerRadius, height: UIConstants.defaultCornerRadius)
        )
        return Path(path.cgPath)
    }
}
