import SwiftUI
import UIKit

// MARK: - Row
struct ChatScreenViewMessage: View {
    @ObservedObject var avatars: AvatarService
    @State private var replySwipeOffset: CGFloat = 0
    @State private var replySwipeArmed = false
    @State private var replySwipeBubbleWidth: CGFloat = 0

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
    let pendingRemovedReactions: Set<String>
    let onRetry: () -> Void
    let onReply: () -> Void
    let onOpenReply: () -> Void
    let onAddReaction: (String) -> Void
    let onRemoveReaction: (String) -> Void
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
            if !container.message.retracted && hasVisibleReactions {
                reactionStrip
            }
        }
    }

    var bubbleView: some View {
        ZStack(alignment: .trailing) {
            if canReply {
                replySwipeIndicator
            }
            bubbleSurface
                .offset(x: replySwipeOffset)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.width
                } action: { width in
                    replySwipeBubbleWidth = width
                }
                .gesture(
                    ChatReplyPanGesture(
                        isEnabled: canReply,
                        bubbleWidth: replySwipeBubbleWidth,
                        onChanged: { distance in
                            replySwipeOffset = -min(distance, 60)
                            replySwipeArmed = distance >= 44
                        },
                        onEnded: { shouldReply in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                replySwipeOffset = 0
                                replySwipeArmed = false
                            }
                            if shouldReply, canReply {
                                onReply()
                            }
                        }
                    )
                )
        }
        .frame(maxWidth: maxWidth, alignment: isOwn ? .trailing : .leading)
        .sensoryFeedback(.selection, trigger: replySwipeArmed) { previousValue, currentValue in
            !previousValue && currentValue
        }
    }

    var bubbleSurface: some View {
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
        .contextMenu {
            menuView
        }
    }

    var replySwipeIndicator: some View {
        Image(systemName: "arrowshape.turn.up.left.fill")
            .font(SharedStyle.Fonts.body3)
            .foregroundStyle(
                replySwipeArmed
                    ? SharedStyle.Colors.Elements.active
                    : SharedStyle.Colors.Text.sub
            )
            .frame(width: 32, height: 32)
            .background(
                SharedStyle.Colors.Elements.inactive.opacity(0.08),
                in: Circle()
            )
            .opacity(replySwipeProgress)
            .scaleEffect(0.75 + replySwipeProgress * 0.25)
            .padding(.trailing, 6)
            .accessibilityHidden(true)
    }

    var replySwipeProgress: CGFloat {
        min(1, abs(replySwipeOffset) / 44)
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
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "trash")
                    .font(SharedStyle.Fonts.body4)
                Text(String(localized: .chatMessageDeleted))
                    .font(SharedStyle.Fonts.body3)
            }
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
                    onOpen: onOpenAttachment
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
                Button(ChatReactionCatalog.quick[0]) {
                    onAddReaction(ChatReactionCatalog.quick[0])
                }
                Button(ChatReactionCatalog.quick[1]) {
                    onAddReaction(ChatReactionCatalog.quick[1])
                }
                Button(ChatReactionCatalog.quick[2]) {
                    onAddReaction(ChatReactionCatalog.quick[2])
                }

                Button(action: onMoreReactions) {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(Text(String(localized: "Chat.reactions.more")))
            }
            .controlGroupStyle(.compactMenu)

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

        if !container.message.retracted, let body = container.message.body, !body.isEmpty {
            Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document") {
                UIPasteboard.general.string = body
            }
        }

        attachmentMenuActions

        if canRetract {
            Divider()
            Button(
                String(localized: "Delete"),
                systemImage: "trash",
                role: .destructive,
                action: onRetract
            )
        }
    }

    @ViewBuilder
    var attachmentMenuActions: some View {
        if availableAttachments.count == 1, let attachment = availableAttachments.first {
            Button(String(localized: .chatAttachmentsOpen), systemImage: "eye") {
                onOpenAttachment(attachment)
            }
            Button(String(localized: .chatAttachmentsShare), systemImage: "square.and.arrow.up") {
                onShareAttachment(attachment)
            }
        } else if availableAttachments.count > 1 {
            Menu {
                ForEach(availableAttachments) { attachment in
                    Button(attachmentMenuTitle(attachment)) {
                        onOpenAttachment(attachment)
                    }
                }
            } label: {
                Label(String(localized: .chatAttachmentsOpen), systemImage: "eye")
            }

            Menu {
                ForEach(availableAttachments) { attachment in
                    Button(attachmentMenuTitle(attachment)) {
                        onShareAttachment(attachment)
                    }
                }
            } label: {
                Label(String(localized: .chatAttachmentsShare), systemImage: "square.and.arrow.up")
            }
        }
    }

    func attachmentMenuTitle(_ attachment: AttachmentSnapshot) -> String {
        let name = attachment.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? String(localized: .chatMessageReplyAttachment) : name
    }
}

// MARK: - Derived values

private extension ChatScreenViewMessage {
    var reactionStrip: some View {
        HStack(spacing: 4) {
            ForEach(container.message.reactions, id: \.reaction) { reaction in
                if pendingRemovedReactions.contains(reaction.reaction) {
                    if reaction.count > 1 {
                        reactionPill(
                            reaction.reaction,
                            count: (reaction.count - 1).formatted(),
                            reactedByMe: false
                        )
                    }
                } else if reaction.reactedByMe, canReact {
                    Button {
                        onRemoveReaction(reaction.reaction)
                    } label: {
                        reactionPill(
                            reaction.reaction,
                            count: reaction.count.formatted(),
                            reactedByMe: true
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    reactionPill(
                        reaction.reaction,
                        count: reaction.count.formatted(),
                        reactedByMe: reaction.reactedByMe
                    )
                }
            }
        }
        .padding(.horizontal, 6)
    }

    func reactionPill(
        _ reaction: String,
        count: String,
        reactedByMe: Bool
    ) -> some View {
        HStack(spacing: 2) {
            Text(reaction)
                .font(.system(size: 14))
            Text(count)
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(reactedByMe ? metaColor : SharedStyle.Colors.Text.sub)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(
            reactedByMe
                ? metaColor.opacity(0.10)
                : SharedStyle.Colors.Elements.inactive.opacity(0.05),
            in: Capsule()
        )
        .contentShape(Capsule())
    }

    var hasVisibleReactions: Bool {
        container.message.reactions.contains { reaction in
            !pendingRemovedReactions.contains(reaction.reaction) || reaction.count > 1
        }
    }

    var availableAttachments: [AttachmentSnapshot] {
        container.message.attachments.filter { attachment in
            let state = attachmentStates[attachment.attachmentID] ?? .remote(attachment)
            return state.phase == .available
        }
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

private struct ChatReplyPanGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
        var isEnabled: Bool
        var bubbleWidth: CGFloat

        init(
            converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter,
            isEnabled: Bool,
            bubbleWidth: CGFloat
        ) {
            self.converter = converter
            self.isEnabled = isEnabled
            self.bubbleWidth = bubbleWidth
        }

        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            guard
                isEnabled,
                bubbleWidth > 0,
                let velocity = converter.localVelocity,
                let translation = converter.localTranslation
            else {
                return false
            }
            return velocity.x < 0 && abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer.view is UIScrollView
        }
    }

    let isEnabled: Bool
    let bubbleWidth: CGFloat
    let onChanged: (CGFloat) -> Void
    let onEnded: (Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(
            converter: converter,
            isEnabled: isEnabled,
            bubbleWidth: bubbleWidth
        )
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let gestureRecognizer = UIPanGestureRecognizer()
        gestureRecognizer.maximumNumberOfTouches = 1
        gestureRecognizer.delegate = context.coordinator
        return gestureRecognizer
    }

    func updateUIGestureRecognizer(
        _: UIPanGestureRecognizer,
        context: Context
    ) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.bubbleWidth = bubbleWidth
    }

    func handleUIGestureRecognizerAction(
        _ gestureRecognizer: UIPanGestureRecognizer,
        context: Context
    ) {
        let distance = max(0, -(context.converter.localTranslation?.x ?? 0))

        switch gestureRecognizer.state {
        case .began, .changed:
            onChanged(distance)

        case .ended:
            onEnded(distance >= 44)

        case .cancelled, .failed:
            onEnded(false)

        default:
            break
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
