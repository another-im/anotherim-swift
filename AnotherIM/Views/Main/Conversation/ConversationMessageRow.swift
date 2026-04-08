import another_xmpp_swift
import SwiftUI

struct ConversationMessageRow: View {
    @Environment(\.router) var router
    @State private var rowWidth: CGFloat = 0

    let message: Message
    let previousMessage: Message?
    let nextMessage: Message?
    let currentUserJid: String?
    let isGroupChat: Bool
    let senderDisplayName: String
    let senderAvatarKey: String?

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.smallSpacing) {
            if isOwnMessage {
                Spacer(minLength: 40)
            }

            if isInbound {
                avatarColumn
            }

            VStack(
                alignment: isOwnMessage ? .trailing : .leading,
                spacing: UIConstants.smallSpacing
            ) {
                if shouldShowSenderName {
                    Text(senderDisplayName)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)
                        .padding(.leading, 4)
                        .frame(maxWidth: maxBubbleWidth, alignment: .leading)
                }

                bubbleBody
                    .frame(maxWidth: maxBubbleWidth, alignment: isOwnMessage ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isInbound {
                if shouldReserveAvatarColumn {
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 40)
                }
            }
        }
        .padding(.horizontal, UIConstants.smallPadding)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: isOwnMessage ? .trailing : .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newValue in
            rowWidth = newValue
        }
    }
}

// MARK: - Layout
private extension ConversationMessageRow {
    var maxBubbleWidth: CGFloat {
        let fallbackWidth = UIScreen.main.bounds.width - (UIConstants.smallPadding * 2)
        let contentWidth = rowWidth > 0.5
            ? rowWidth - (UIConstants.smallPadding * 2)
            : fallbackWidth
        return max(0, contentWidth * 0.75)
    }

    @ViewBuilder
    var avatarColumn: some View {
        if shouldReserveAvatarColumn {
            if shouldShowAvatar {
                SharedAvatarView(
                    iconType: .charCircle(senderDisplayName),
                    iconSize: .extraSmall
                )
            } else {
                Spacer()
                    .frame(width: SharedListRowIconSize.extraSmall.size)
            }
        }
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
        if message.isAttachment {
            return EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        }

        return EdgeInsets(
            top: 8,
            leading: 10,
            bottom: 6,
            trailing: 10
        )
    }

    var metaPadding: EdgeInsets {
        if message.isAttachment {
            return EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4)
        }

        return EdgeInsets(top: 0, leading: 10, bottom: 8, trailing: 10)
    }
}

// MARK: - Content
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

            if isOwnMessage {
                outboundStatusView
            }
        }
        .background {
            if message.isAttachment {
                Capsule()
                    .fill(.regularMaterial)
            }
        }
    }

    @ViewBuilder
    var outboundStatusView: some View {
        switch message.status {
        case .pending:
            ProgressView()
                .controlSize(.small)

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

// MARK: - Bubble
private extension ConversationMessageRow {
    var messageBubbleShape: some Shape {
        ConversationMessageBubble(
            direction: message.direction,
            tail: bubbleTail
        )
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
}

private enum BubbleTail {
    case none
    case leading
    case trailing
}

private struct ConversationMessageBubble: Shape {
    let direction: Message.Direction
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

// MARK: - Computed Properties
private extension ConversationMessageRow {
    var isOwnMessage: Bool {
        message.direction == .outbound
    }

    var isInbound: Bool {
        !isOwnMessage
    }

    var sameAuthorAsPrevious: Bool {
        guard let previousMessage else { return false }
        return previousMessage.direction == message.direction
            && previousMessage.senderId == message.senderId
    }

    var sameAuthorAsNext: Bool {
        guard let nextMessage else { return false }
        return nextMessage.direction == message.direction
            && nextMessage.senderId == message.senderId
    }

    var shouldReserveAvatarColumn: Bool {
        isGroupChat
    }

    var shouldShowAvatar: Bool {
        isGroupChat && isInbound && !sameAuthorAsNext
    }

    var shouldShowSenderName: Bool {
        isGroupChat && isInbound && !sameAuthorAsPrevious
    }

    var showsLockIcon: Bool {
        switch message.encryption {
        case .omemoEncrypted, .omemoDecrypted, .omemoNotForThisDevice:
            return true

        default:
            return false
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

    var bubbleTail: BubbleTail {
        guard !sameAuthorAsNext else { return .none }
        return isOwnMessage ? .trailing : .leading
    }
}

// MARK: - Context Menu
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
