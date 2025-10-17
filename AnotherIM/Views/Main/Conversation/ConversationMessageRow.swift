import another_xmpp_swift
import Foundation
import SwiftUI

struct ConversationMessageRow: View {
    @Environment(\.router) var router

    let message: Message

    @Binding var isSelectMode: Bool
    @Binding var isSelected: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.defaultSpacing) {
                if isSelectMode {
                    ZStack {
                        Circle()
                            .stroke(Color.Material.Shape.separator, lineWidth: 1)
                            .frame(width: 20, height: 20)

                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .resizable()
                                .frame(width: 20, height: 20)
                                .foregroundStyle(Color.Material.Elements.active)
                        }
                    }
                }

                if message.direction == .outbound {
                    Spacer()
                }

                ConversationMessageContainer(message: message)
                    .background(message.direction == .outbound ? Color.Material.Shape.alternate : Color.Material.Shape.white)
                    .clipShape(ConversationMessageBubble(direction: message.direction))
                    .contentShape(ContentShapeKinds.contextMenuPreview, ConversationMessageBubble(direction: message.direction))
                    .contextMenu {
                        Button(L10n.Chat.Message.Actions.reply, systemImage: "arrowshape.turn.up.left") {
                            // reply
                        }

                        Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
                            UIPasteboard.general.string = message.body
                            router.showStatusToast(
                                .normal(
                                    iconName: "document.on.document",
                                    title: L10n.Chat.Message.Status.copied
                                )
                            )
                        }

                        Button(L10n.Chat.Message.Actions.edit, systemImage: "pencil") {
                            // edit
                        }

                        Button(L10n.Chat.Message.Actions.select, systemImage: "checkmark.circle") {
                            // select
                            // isSelectMode = true
                            // isSelected = true
                        }

                        Button(L10n.Chat.Message.Actions.delete, systemImage: "trash", role: .destructive) {
                            // delete
                        }
                    }
                    .disabled(isSelectMode)

                if message.direction == .inbound {
                    Spacer()
                }
            }
            .padding(.horizontal, 8)
        }
        .highPriorityGesture(
            TapGesture().onEnded {
                isSelected.toggle()
                uiLogger.log("message.tap", .debug, "Selected message", ["msg": "\(message)"], nil)
            },
            isEnabled: isSelectMode
        )
    }
}

struct ConversationMessageBubble: Shape {
    let direction: Message.Direction

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: direction == .outbound ? [.topRight, .topLeft, .bottomLeft] : [.topRight, .topLeft, .bottomRight],
            cornerRadii: CGSize(width: 16, height: 16)
        )
        return Path(path.cgPath)
    }
}
