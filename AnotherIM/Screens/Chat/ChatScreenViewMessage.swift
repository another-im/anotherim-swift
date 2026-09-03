import SwiftUI
import UIKit

// MARK: - Row
struct ChatScreenViewMessage: View {
    @ObservedObject var avatars: AvatarService

    let owner: BareJID
    let container: ChatMessageContainerItem
    let canRetry: Bool
    let canReply: Bool
    let canReact: Bool
    let canEdit: Bool
    let canRetract: Bool
    let allowsPlaintextFallback: Bool
    let replyTarget: MessageSnapshot?
    let replyPeerName: String
    let attachmentStates: [String: AttachmentPresentationState]
    let busyAttachmentIDs: Set<String>
    let onRetry: () -> Void
    let onReply: () -> Void
    let onOpenReply: () -> Void
    let onReaction: (String) -> Void
    let onMoreReactions: () -> Void
    let onEdit: () -> Void
    let onRetract: () -> Void
    let onPlaintextFallback: () -> Void
    let onOpenAttachment: (AttachmentSnapshot) -> Void
    let onShareAttachment: (AttachmentSnapshot) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Spacing.small) {
            if isOwn {
                Spacer(minLength: 0)
            }
            leadingAccessory
            messageStack
            if !isOwn {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, SharedStyle.Padding.small)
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

    var messageStack: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: 2) {
            bubbleView
            if !container.message.retracted && !container.message.reactions.isEmpty {
                reactionStrip
            }
        }
    }

    var bubbleView: some View {
        VStack(alignment: .leading, spacing: 0) {
            senderNameView
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                if container.message.hasReply && !container.message.retracted {
                    replyPreview
                }
                messageContent
            }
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
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(SharedStyle.Colors.Chat.inboundAttr.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 10)
                .padding(.top, 4)
                .padding(.trailing, 4)
        }
    }

    @ViewBuilder
    var messageContent: some View {
        switch (container.message.retracted, container.message.encryption) {
        case (true, _):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "trash")
                Text(String(localized: .chatMessageDeleted))
            }
            .font(SharedStyle.Fonts.body2)
            .foregroundStyle(SharedStyle.Colors.Chat.systemText)

        case (false, .notForThisDevice) where container.message.body == nil && container.message.attachments.isEmpty:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "iphone.slash")
                    .frame(width: 16, alignment: .top)
                    .padding(.top, 2)
                Text(container.message.body ?? fallbackText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
            .font(SharedStyle.Fonts.body2)
            .foregroundStyle(SharedStyle.Colors.Chat.systemText)

        case (false, .failed) where container.message.body == nil && container.message.attachments.isEmpty:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lock.slash")
                    .frame(width: 16, alignment: .top)
                    .padding(.top, 2)
                Text(fallbackText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
            .font(SharedStyle.Fonts.body2)
            .foregroundStyle(SharedStyle.Colors.Chat.systemText)

        default:
            if !container.message.attachments.isEmpty {
                ChatScreenAttachmentView(
                    attachments: container.message.attachments,
                    states: attachmentStates,
                    busyAttachmentIDs: busyAttachmentIDs,
                    onOpen: onOpenAttachment,
                    onShare: onShareAttachment
                )
            } else if let body = container.message.body, !body.isEmpty {
                Text(body)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            } else {
                Text(fallbackText)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
        }
    }
}

// MARK: - Meta
private extension ChatScreenViewMessage {
    var metaRow: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Text(ChatDateFormatting.chatBubbleTimeString(
                for: container.message.timestamp.unixTsMilliseconds
            ))
            .font(SharedStyle.Fonts.sub1)
            .foregroundStyle(metaColor)
            .opacity(0.7)

            if container.message.edited && !container.message.retracted {
                Text(String(localized: .chatMessageEdited))
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(metaColor)
                    .opacity(0.7)
            }

            if lockVisible && container.message.attachments.isEmpty {
                Image(systemName: encryptionIconName)
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(metaColor)
            }

            if isOwn {
                deliveryView
            }
        }
        .padding(metaPadding)
    }

    var deliveryView: some View {
        SharedMessageDeliveryIndicator(
            delivery: container.message.delivery,
            displayed: container.message.displayed,
            paleColor: metaColor,
            brightColor: metaColor
        )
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
        if canReact {
            ControlGroup {
                ForEach(ChatReactionCatalog.quick.prefix(4), id: \.self) { reaction in
                    Button(reaction) {
                        onReaction(reaction)
                    }
                }
            }

            ControlGroup {
                ForEach(ChatReactionCatalog.quick.dropFirst(4), id: \.self) { reaction in
                    Button(reaction) {
                        onReaction(reaction)
                    }
                }

                Button(action: onMoreReactions) {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(Text(String(localized: "Chat.reactions.more")))
            }

            Divider()
        }

        if canReply {
            Button(
                String(localized: .chatMessageActionsReply),
                systemImage: "arrowshape.turn.up.left",
                action: onReply
            )
        }

        if canRetry {
            Button(
                String(localized: .chatMessageActionsRetry),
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

        if canEdit {
            Button(
                String(localized: .chatMessageActionsEdit),
                systemImage: "pencil",
                action: onEdit
            )
        }

        if canRetract {
            Button(
                String(localized: "Delete"),
                systemImage: "trash",
                role: .destructive,
                action: onRetract
            )
        }

        if !container.message.retracted, let body = container.message.body, !body.isEmpty {
            Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document") {
                UIPasteboard.general.string = body
            }
        }
    }
}

// MARK: - Derived values

private extension ChatScreenViewMessage {
    var reactionStrip: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: 3) {
            ForEach(reactionRows.indices, id: \.self) { rowIndex in
                HStack(spacing: SharedStyle.Spacing.small) {
                    ForEach(reactionRows[rowIndex], id: \.reaction) { reaction in
                        reactionButton(reaction)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
    }

    var reactionRows: [[MessageReactionSnapshot]] {
        let reactions = container.message.reactions
        return stride(from: 0, to: reactions.count, by: 4).map { startIndex in
            Array(reactions[startIndex ..< min(startIndex + 4, reactions.count)])
        }
    }

    func reactionButton(_ reaction: MessageReactionSnapshot) -> some View {
        Button {
            onReaction(reaction.reaction)
        } label: {
            HStack(spacing: 3) {
                Text(reaction.reaction)
                Text(reaction.count.formatted())
                    .font(SharedStyle.Fonts.sub1)
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Padding.small)
            .frame(minHeight: 28)
            .background(
                reaction.reactedByMe
                    ? metaColor.opacity(0.22)
                    : SharedStyle.Colors.Elements.inactive.opacity(0.14),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .stroke(
                        metaColor.opacity(reaction.reactedByMe ? 0.65 : 0.18),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(!canReact)
    }

    var replyPreview: some View {
        ChatReplyPreview(
            author: replyAuthor,
            quotedBody: replyTarget?.body ?? container.message.replyBody,
            retracted: replyTarget?.retracted ?? container.message.replyRetracted,
            attachments: replyTarget?.attachments ?? [],
            attachmentStates: attachmentStates,
            accentColor: metaColor,
            action: container.message.replyLocalID == nil ? nil : onOpenReply
        )
    }

    var replyAuthor: String {
        if let replyTarget {
            return replyTarget.direction == .outbound
                ? String(localized: .chatMessageYou)
                : replyPeerName
        }
        guard let fromJID = container.message.replyFromJID else { return replyPeerName }
        let bareJID = String(fromJID.split(separator: "/", maxSplits: 1).first ?? Substring(fromJID))
        return bareJID == owner.rawValue ? String(localized: .chatMessageYou) : replyPeerName
    }

    var isOwn: Bool {
        container.message.direction == .outbound
    }

    var maxWidth: CGFloat {
        UIScreen.main.bounds.width * 0.70
    }

    var metaColor: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    var bubbleBackground: AnyShapeStyle {
        if isOwn {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        SharedStyle.Colors.Chat.outboundStartGradient,
                        SharedStyle.Colors.Chat.outboundEndGradient
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }

        return AnyShapeStyle(SharedStyle.Colors.Chat.inbound)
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
        guard !container.message.retracted else { return false }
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
                    width: SharedStyle.CornerRadius.default,
                    height: SharedStyle.CornerRadius.default
                )
            ).cgPath
        )
    }
}
