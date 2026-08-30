import SwiftUI
import UIKit

// MARK: - Row
struct ChatScreenViewMessage: View {
    @ObservedObject var avatars: AvatarService

    let owner: BareJID
    let container: ChatMessageContainerItem
    let canRetry: Bool
    let allowsPlaintextFallback: Bool
    let attachmentStates: [String: AttachmentPresentationState]
    let busyAttachmentIDs: Set<String>
    let onRetry: () -> Void
    let onPlaintextFallback: () -> Void
    let onOpenAttachment: (AttachmentSnapshot) -> Void
    let onShareAttachment: (AttachmentSnapshot) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.Spacing.small) {
            if isOwn {
                Spacer(minLength: 0)
            }
            leadingAccessory
            bubbleView
            if !isOwn {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, UIConstants.Padding.small)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
    }
}

// MARK: - Layout
private extension ChatScreenViewMessage {
    @ViewBuilder
    var leadingAccessory: some View {
        if !isOwn && container.config.reservesAvatarSpace {
            ZStack(alignment: .bottomLeading) {
                if container.config.showsAvatar {
                    avatarView
                }
            }
            .frame(width: SharedListRowIconSize.extraSmall.size)
        }
    }

    var bubbleView: some View {
        VStack(alignment: .leading, spacing: 0) {
            senderNameView
            messageContent
                .padding(contentPadding)
            metaRow
        }
        .background(bubbleBackground)
        .clipShape(ChatMessageBubble(isOwn: isOwn))
        .contentShape(ChatMessageBubble(isOwn: isOwn))
        .frame(maxWidth: maxWidth, alignment: isOwn ? .trailing : .leading)
        .contextMenu {
            menuView
        }
    }
}

// MARK: - Content
private extension ChatScreenViewMessage {
    @ViewBuilder
    var senderNameView: some View {
        if container.config.showsSenderName && !isOwn {
            Text(container.config.senderDisplayName)
                .font(.body3)
                .foregroundStyle(Color.Material.Chat.inboundAttr.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 10)
                .padding(.top, 4)
                .padding(.trailing, 4)
        }
    }

    @ViewBuilder
    var messageContent: some View {
        switch container.message.encryption {
        case .notForThisDevice where container.message.body == nil && container.message.attachments.isEmpty:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "iphone.slash")
                    .frame(width: 16, alignment: .top)
                    .padding(.top, 2)
                Text(container.message.body ?? fallbackText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
            .font(.body2)
            .foregroundStyle(Color.Material.Chat.systemText)

        case .failed where container.message.body == nil && container.message.attachments.isEmpty:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.slash")
                    .frame(width: 16, alignment: .top)
                    .padding(.top, 2)
                Text(fallbackText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
            .font(.body2)
            .foregroundStyle(Color.Material.Chat.systemText)

        default:
            VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
                if !container.message.attachments.isEmpty {
                    ChatScreenAttachmentView(
                        attachments: container.message.attachments,
                        states: attachmentStates,
                        busyAttachmentIDs: busyAttachmentIDs,
                        onOpen: onOpenAttachment,
                        onShare: onShareAttachment
                    )
                }

                if let body = container.message.body, !body.isEmpty {
                    Text(body)
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.main)
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                } else if container.message.attachments.isEmpty {
                    Text(fallbackText)
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.main)
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                }
            }
        }
    }
}

// MARK: - Meta
private extension ChatScreenViewMessage {
    var metaRow: some View {
        HStack(spacing: UIConstants.Spacing.small) {
            Text(ChatDateFormatting.chatBubbleTimeString(
                for: container.message.timestamp.unixTsMilliseconds
            ))
            .font(.sub1)
            .foregroundStyle(metaColor)
            .opacity(0.7)

            if lockVisible {
                Image(systemName: encryptionIconName)
                    .font(.sub1)
                    .foregroundStyle(metaColor)
            }

            if isOwn {
                deliveryView
            }
        }
        .padding(metaPadding)
    }

    @ViewBuilder
    var deliveryView: some View {
        switch container.message.delivery {
        case .pending:
            ProgressView()
                .controlSize(.small)

        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.sub1)
                .foregroundStyle(Color.Status.red)

        case .delivered:
            Image(systemName: "checkmark.circle.fill")
                .font(.sub1)
                .foregroundStyle(metaColor)

        case .sent, .archived:
            Image(systemName: "paperplane.fill")
                .font(.sub1)
                .foregroundStyle(metaColor)

        case .received:
            EmptyView()
        }
    }
}

// MARK: - Avatar and menu
private extension ChatScreenViewMessage {
    var avatarView: some View {
        SharedAvatarView(
            iconType: avatars.iconType(for: container.message.dialogJID, account: owner),
            iconSize: .extraSmall
        )
    }

    @ViewBuilder
    var menuView: some View {
        if canRetry {
            Button(
                L10n.Chat.Message.Actions.retry,
                systemImage: "paperplane.fill",
                action: onRetry
            )
        }

        if allowsPlaintextFallback {
            Button(
                "Send unencrypted",
                systemImage: "lock.open",
                action: onPlaintextFallback
            )
        }

        if let body = container.message.body, !body.isEmpty {
            Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
                UIPasteboard.general.string = body
            }
        }
    }
}

// MARK: - Derived values

private extension ChatScreenViewMessage {
    var isOwn: Bool {
        container.message.direction == .outbound
    }

    var maxWidth: CGFloat {
        UIScreen.main.bounds.width * 0.70
    }

    var metaColor: Color {
        isOwn ? .Material.Chat.outboundAttr : .Material.Chat.inboundAttr
    }

    var bubbleBackground: AnyShapeStyle {
        if isOwn {
            return AnyShapeStyle(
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

        return AnyShapeStyle(Color.Material.Chat.inbound)
    }

    var contentPadding: EdgeInsets {
        .init(
            top: container.config.showsSenderName ? 4 : 8,
            leading: 10,
            bottom: 6,
            trailing: 10
        )
    }

    var metaPadding: EdgeInsets {
        .init(top: 0, leading: 10, bottom: 8, trailing: 10)
    }

    var lockVisible: Bool {
        switch container.message.encryption {
        case .omemo1, .omemo2, .decrypted:
            return true

        case .none, .notForThisDevice, .failed:
            return false
        }
    }

    var encryptionIconName: String {
        "lock.fill"
    }

    var fallbackText: String {
        switch container.message.encryption {
        case .notForThisDevice:
            return "Encrypted message was not addressed to this device"

        case .failed:
            return "Message decryption failed"

        default:
            return "…"
        }
    }
}

private struct ChatMessageBubble: Shape {
    let isOwn: Bool

    func path(in rect: CGRect) -> Path {
        Path(
            UIBezierPath(
                roundedRect: rect,
                byRoundingCorners: isOwn
                    ? [.topLeft, .topRight, .bottomLeft]
                    : [.topLeft, .topRight, .bottomRight],
                cornerRadii: .init(
                    width: UIConstants.CornerRadius.default,
                    height: UIConstants.CornerRadius.default
                )
            ).cgPath
        )
    }
}
