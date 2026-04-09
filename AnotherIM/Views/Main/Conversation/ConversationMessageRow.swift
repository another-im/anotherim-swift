import another_xmpp_swift
import SwiftUI

struct ConversationMessageRow: View {
    @Environment(\.router) var router

    let message: Message
    let previousMessage: Message?
    let nextMessage: Message?
    let isGroupChat: Bool
    let senderDisplayName: String

    private var grouping: ConversationMessageGrouping {
        ConversationMessageGrouping(
            message: message,
            previousMessage: previousMessage,
            nextMessage: nextMessage,
            isGroupChat: isGroupChat
        )
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.smallSpacing) {
            if grouping.isOwnMessage {
                Spacer(minLength: 0)
            }

            if grouping.showAvatar {
                avatarView
            }

            bubbleStack

            if !grouping.isOwnMessage {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, UIConstants.smallPadding)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: grouping.isOwnMessage ? .trailing : .leading)
    }
}

private extension ConversationMessageRow {
    var bubbleStack: some View {
        VStack(
            alignment: grouping.isOwnMessage ? .trailing : .leading,
            spacing: UIConstants.smallSpacing
        ) {
            if grouping.showSenderName {
                Text(senderDisplayName)
                    .font(.title2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .lineLimit(1)
                    .padding(.leading, 4)
                    .frame(maxWidth: placeholderWitdh, alignment: .leading)
            }

            bubbleBody
                .frame(
                    maxWidth: placeholderWitdh,
                    alignment: grouping.isOwnMessage ? .trailing : .leading
                )
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var avatarView: some View {
        SharedAvatarView(
            iconType: .charCircle(senderDisplayName),
            iconSize: .extraSmall
        )
        .frame(width: SharedListRowIconSize.extraSmall.size)
    }

    var bubbleBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            messageContent
                .padding(contentPadding)

            messageMeta
                .padding(metaPadding)
        }
        .layoutPriority(1)
        .background(bubbleBackground)
        .clipShape(messageBubbleShape)
        .contentShape(messageBubbleShape)
        .contentShape(ContentShapeKinds.contextMenuPreview, messageBubbleShape)
        .contextMenu {
            messageContextMenu()
        }
    }

    var contentPadding: EdgeInsets {
        message.isAttachment
            ? EdgeInsets()
            : EdgeInsets(top: 8, leading: 10, bottom: 6, trailing: 10)
    }

    var metaPadding: EdgeInsets {
        message.isAttachment
            ? EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4)
            : EdgeInsets(top: 0, leading: 10, bottom: 8, trailing: 10)
    }

    private var placeholderWitdh: Double {
        UIScreen.main.bounds.width * 0.75
    }
}

private extension ConversationMessageRow {
    @ViewBuilder
    var messageContent: some View {
        if message.isAttachment {
            ConversationAttachmentView(message: message)
        } else if message.encryption == .omemoNotForThisDevice {
            Label(message.body ?? "...", systemImage: "iphone.slash")
                .font(.body2)
                .foregroundStyle(Color.Material.Chat.systemText)
                .multilineTextAlignment(.leading)
        } else {
            Text(message.body ?? "...")
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)
        }
    }

    var messageMeta: some View {
        HStack(spacing: UIConstants.smallSpacing) {
            Text(ChatDateFormatting.chatBubbleTimeString(for: message.ts))
                .font(.sub1)
                .foregroundStyle(metaColor)
                .opacity(0.7)

            if showsLockIcon {
                Image(systemName: "lock.fill")
                    .font(.sub1)
                    .foregroundStyle(metaColor)
            }

            if grouping.isOwnMessage {
                outboundStatusView
            }
        }
        .background {
            if message.isAttachment {
                Capsule().fill(.regularMaterial)
            }
        }
    }

    @ViewBuilder
    var outboundStatusView: some View {
        switch message.status {
        case .pending:
            ProgressView().controlSize(.small)

        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.sub1)
                .foregroundStyle(Color.Rainbow.red800)

        case .sent:
            Image(systemName: "paperplane.fill")
                .font(.sub1)
                .foregroundStyle(metaColor)

        case .delivered:
            Image(systemName: "checkmark")
                .font(.sub1)
                .foregroundStyle(metaColor)
        }
    }
}

private extension ConversationMessageRow {
    var messageBubbleShape: some Shape {
        ConversationMessageBubble(tail: grouping.bubbleTail)
    }

    var bubbleBackground: AnyShapeStyle {
        switch message.direction {
        case .inbound:
            AnyShapeStyle(Color.Material.Chat.inbound)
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

    var showsLockIcon: Bool {
        switch message.encryption {
        case .omemoEncrypted, .omemoDecrypted, .omemoNotForThisDevice:
            true
        default:
            false
        }
    }

    var metaColor: Color {
        switch message.direction {
        case .outbound:
            Color.Material.Chat.outboundAttr
        case .inbound:
            Color.Material.Chat.inboundAttr
        }
    }
}

private struct ConversationMessageBubble: Shape {
    let tail: BubbleTail

    func path(in rect: CGRect) -> Path {
        let radius = UIConstants.defaultCornerRadius
        let corners: UIRectCorner = switch tail {
        case .none:
            .allCorners
        case .leading:
            [.topLeft, .topRight, .bottomRight]
        case .trailing:
            [.topLeft, .topRight, .bottomLeft]
        }

        let bezierPath = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )

        return Path(bezierPath.cgPath)
    }
}

private extension ConversationMessageRow {
    @ViewBuilder
    func messageContextMenu() -> some View {
        switch message.status {
        case .failed:
            Button(L10n.Chat.Message.Actions.retry, systemImage: "paperplane.fill") {
                // TODO: retry message
            }

        default:
            Button(L10n.Chat.Message.Actions.reply, systemImage: "arrowshape.turn.up.left") {
                Task {
                    await appStore.send(.conversation(.replyToMessage(message: message)))
                }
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

            Button(L10n.Chat.Message.Actions.delete, systemImage: "trash", role: .destructive) {
                Task {
                    await appStore.send(.conversation(.deleteMessage(
                        dialogId: message.dialogId,
                        messageId: message.id
                    )))
                }
            }
        }
    }
}
