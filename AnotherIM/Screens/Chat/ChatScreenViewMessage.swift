import SwiftUI
import UIKit

// MARK: - Row
/// One message bubble: the reply quote, the attachments (drawn by
/// `AttachmentBubbleView`, the attachments people's view), the body, the
/// meta row (time, edited, lock, delivery), the reaction chips, and the context menu with the quick reactions.
struct ChatScreenViewMessage: View {
    @ObservedObject var avatars: AvatarService
    @State private var replySwipeOffset: CGFloat = 0
    @State private var replySwipeArmed = false
    @State private var replySwipeBubbleWidth: CGFloat = 0

    let owner: BareJID
    let chat: BareJID
    let container: ChatMessageContainerItem
    let canRetry: Bool
    let canReply: Bool
    let canReact: Bool
    let canEdit: Bool
    let canRetract: Bool
    let canForward: Bool
    let allowsPlaintextFallback: Bool
    /// The reply quote's author line ("You" for our own).
    let replyAuthor: String
    let onRetry: () -> Void
    let onReply: () -> Void
    let onOpenReply: () -> Void
    let onReact: (String) -> Void
    let onMoreReactions: () -> Void
    let onEdit: () -> Void
    let onForward: () -> Void
    /// Delete was asked; the screen asks whether for everyone or for us.
    let onDelete: () -> Void
    let onPlaintextFallback: () -> Void
    let onCopy: () -> Void
    // Group chats (GROUPCHATS-SPEC.md §5.4). Names, colours and avatars come
    // from the authors model, never through the row's config (§0 p. 2).
    @ObservedObject var authors: RoomAuthorsModel = RoomAuthorsModel.none
    var isGroupChat = false
    var canModerate = false
    /// `message delete`: off this device, offered beside a retraction.
    var canDeleteForMe = false
    var canMessagePrivately = false
    var onMention: () -> Void = {}
    var onMessagePrivately: () -> Void = {}
    var onModerate: () -> Void = {}
    var onOpenAuthor: () -> Void = {}
    var onAcceptInvite: () -> Void = {}
    var onDeclineInvite: () -> Void = {}
    var onJoinCall: (Bool) -> Void = { _ in }
    var onDeclineCall: () -> Void = {}
    /// "Edit history": the earlier forms libtacky kept (`has_history`).
    var onShowHistory: () -> Void = {}
    /// Pin / Unpin for this account (ChatPins.swift); the row's config says which.
    var canPin = false
    var onTogglePin: () -> Void = {}
    /// The menu's Select, and a tap on the row in selection mode: picks or unpicks it.
    var onToggleSelection: () -> Void = {}

    private var message: TackyMessage { container.message }

    var body: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Spacing.small) {
            ChatSelectionCircle(mark: container.config.selection)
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
        .background(
            container.config.isHighlighted
                ? SharedStyle.Colors.Elements.active.opacity(0.14)
                : (mentionsMe ? SharedStyle.Colors.Elements.active.opacity(0.06) : Color.clear)
        )
        .animation(.easeOut(duration: 0.4), value: container.config.isHighlighted)
        .modifier(ChatSelectionTap(mark: container.config.selection, message: message, action: onToggleSelection))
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
            if let call = message.call {
                ChatCallLogView(call: call, date: message.date, isOwn: isOwn)
            } else {
                bubbleView
                if !message.retracted && !message.reactions.isEmpty {
                    reactionStrip
                }
            }
        }
    }

    var bubbleView: some View {
        ZStack(alignment: .trailing) {
            if canReply && !isSelecting {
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
                        isEnabled: canReply && !isSelecting,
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
        .modifier(ChatBubbleWidth(isOwn: isOwn))
        .sensoryFeedback(.selection, trigger: replySwipeArmed) { previousValue, currentValue in
            !previousValue && currentValue
        }
    }

    var bubbleSurface: some View {
        VStack(alignment: .leading, spacing: 0) {
            senderNameView
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                if message.isForward && !message.retracted {
                    forwardHeader
                }
                if hasReply && !message.retracted {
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
            if !isSelecting {
                menuView
            }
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
            Text(isGroupChat ? authors.name(for: message, fallback: container.config.senderDisplayName) : container.config.senderDisplayName)
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(authors.color(forNick: message.nick) ?? SharedStyle.Colors.Chat.inboundAttr.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 10)
                .padding(.top, 4)
                .padding(.trailing, 4)
        }
    }

    /// C7: "Forwarded from <author>, <date>"; a bare `forward_from` is named as a reply header is.
    var forwardHeader: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrowshape.turn.up.right")
            Text(forwardText)
                .lineLimit(2)
        }
        .font(SharedStyle.Fonts.sub1)
        .foregroundStyle(metaColor)
    }

    var forwardText: String {
        let author: String
        if !message.forwardAuthor.isEmpty {
            author = message.forwardAuthor
        } else {
            let from = message.forwardFrom
            let bare = String(from.split(separator: "/", maxSplits: 1).first ?? Substring(from)).lowercased()
            author = bare == owner.rawValue ? String(localized: .chatMessageYou) : (bare.split(separator: "@").first.map(String.init) ?? from)
        }
        if message.forwardDate > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(message.forwardDate))
            let when = date.formatted(date: .abbreviated, time: .shortened)
            return String(localized: "Chat.message.forwardedFromWithDate", defaultValue: "Forwarded from \(author), \(when)")
        }
        return String(localized: "Chat.message.forwardedFrom", defaultValue: "Forwarded from \(author)")
    }

    @ViewBuilder
    var messageContent: some View {
        if message.retracted {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "trash")
                    .font(SharedStyle.Fonts.body4)
                Text(tombstoneText)
                    .font(SharedStyle.Fonts.body3)
            }
            .foregroundStyle(SharedStyle.Colors.Chat.systemText)
        } else if let invite = message.invite {
            RoomInviteCard(invite: invite, isOwn: isOwn, onAccept: onAcceptInvite, onDecline: onDeclineInvite)
        } else if let callInvite = message.callInvite {
            RoomCallInviteCard(invite: callInvite, isOwn: isOwn, onJoin: onJoinCall, onDecline: onDeclineCall)
        } else if let location = message.location {
            ChatLocationCard(location: location, updated: message.editedTimestamp > 0 ? dateFromMicroseconds(message.editedTimestamp) : message.date)
        } else if let card = message.contactCard {
            ChatContactCard(avatars: avatars, card: card, owner: owner)
        } else {
            if !message.attachments.isEmpty {
                VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                        AttachmentBubbleView(attachment: attachment, message: message, owner: owner, chat: chat)
                    }
                }
            }
            if !message.body.isEmpty {
                // Our own bubble is the accent in Night: a mention on it in the bubble's words' colour.
                Text(message.mentions.isEmpty ? AttributedString(message.body) : MentionText.attributed(message.body, mentions: message.mentions, tint: isOwn ? metaColor : SharedStyle.Colors.Elements.active))
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(metaColor)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
                    .textSelection(.enabled)
            } else if message.attachments.isEmpty {
                Text(fallbackText)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Chat.systemText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
            ForEach(message.linkPreviews, id: \.url) { preview in
                ChatLinkPreviewCard(preview: preview, accent: metaColor)
            }
        }
    }

    /// "Message deleted", or who moderated it and why (XEP-0425).
    var tombstoneText: String {
        let moderator = message.moderatedBy
        guard !moderator.isEmpty else { return String(localized: .chatMessageDeleted) }
        let who = RoomAddress.nick(ofOccupant: moderator) ?? moderator
        let base = String(localized: "Rooms.message.moderated", defaultValue: "Deleted by moderator \(who)")
        let reason = message.moderationReason
        return reason.isEmpty ? base : "\(base): \(reason)"
    }

    var mentionsMe: Bool {
        isGroupChat && message.mentionsMe
    }

    /// Read from the authors model, so a demotion takes the item off rows
    /// already on screen (a cell is configured once, §0 p. 2).
    var offersModeration: Bool {
        guard isGroupChat else { return canModerate }
        return authors.canModerate && !isOwn && !message.retracted && message.call == nil
    }

    var offersPrivateMessage: Bool {
        isGroupChat ? authors.realJID(forNick: message.nick) != nil : canMessagePrivately
    }

    /// A row with neither body nor attachment: the backend's word for why (a decrypt failure), or nothing.
    var fallbackText: String {
        if !message.error.isEmpty { return message.error }
        if message.failReason == "decrypt" {
            return String(localized: .chatsListLastMsgDecryptionFailed)
        }
        return "…"
    }
}

// MARK: - Meta
private extension ChatScreenViewMessage {
    var metaRow: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Text(ChatDateFormatting.timeOfDayFormatter.string(from: message.date))
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(metaColor)
                .opacity(0.7)

            // A live location's moves are corrections of its row: no "edited" for them.
            if message.edited && !message.retracted && message.location == nil {
                Text(String(localized: .chatMessageEdited))
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(metaColor)
                    .opacity(0.7)
            }

            if container.config.isPinned {
                ChatPinGlyph(color: metaColor)
            }

            if message.isEncrypted && !message.retracted {
                Image(systemName: "lock.fill")
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(metaColor)
            }

            if isOwn && !message.retracted {
                SharedMessageDeliveryIndicator(
                    serverStatus: message.serverStatus,
                    // A room has no read receipts: "sent" (its echo) is all there is (§3.5).
                    remoteStatus: isGroupChat ? "" : message.remoteStatus,
                    paleColor: metaColor,
                    brightColor: metaColor
                )
            }
        }
        .padding(metaPadding)
    }
}

// MARK: - Avatar and menu
private extension ChatScreenViewMessage {
    @ViewBuilder
    var avatarView: some View {
        if isGroupChat {
            // A room author: their own avatar where the room shows their JID, else letters by nick.
            if let jid = authors.realJID(forNick: message.nick) {
                SharedAvatarView(iconType: avatars.iconType(for: jid, account: owner), iconSize: .extraSmall, letterSource: message.nick)
                    .task { await avatars.request(jid, account: owner) }
                    .onTapGesture(perform: onOpenAuthor)
            } else if let key = authors.letterKey(forNick: message.nick) {
                SharedAvatarView(iconType: .charCircle(key), iconSize: .extraSmall, letterSource: message.nick)
                    .onTapGesture(perform: onOpenAuthor)
            }
        } else {
            SharedAvatarView(
                iconType: avatars.iconType(for: chat, account: owner),
                iconSize: .extraSmall
            )
        }
    }

    @ViewBuilder
    var menuView: some View {
        if canReact {
            ControlGroup {
                ForEach(ChatReactionCatalog.quick, id: \.self) { emoji in
                    Button(emoji) {
                        onReact(emoji)
                    }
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
            Button(String(localized: .chatMessageActionsReply), systemImage: "arrowshape.turn.up.left", action: onReply)
        }

        if isGroupChat, !isOwn, !message.nick.isEmpty {
            Button(String(localized: "Rooms.message.mention", defaultValue: "Mention"), systemImage: "at", action: onMention)
            if offersPrivateMessage {
                Button(String(localized: "Rooms.message.private", defaultValue: "Message privately"), systemImage: "bubble.left", action: onMessagePrivately)
            }
            Button(String(localized: "Rooms.message.author", defaultValue: "About \(message.nick)"), systemImage: "person.crop.circle", action: onOpenAuthor)
        }

        if canRetry {
            // Why it failed, in the words of whatever refused it (libtacky 1.1).
            if !message.error.isEmpty {
                Text(message.error)
            }
            Button(String(localized: .chatMessageActionsRetry), systemImage: "paperplane.fill", action: onRetry)
        }

        if allowsPlaintextFallback {
            Button(
                String(localized: "Chat.message.actions.sendUnencrypted", defaultValue: "Send without encryption"),
                systemImage: "lock.open",
                action: onPlaintextFallback
            )
        }

        if canEdit {
            Button(editTitle, systemImage: "pencil", action: onEdit)
        }

        if message.hasHistory {
            Button(
                String(localized: "Chat.message.actions.history", defaultValue: "Edit history"),
                systemImage: "clock.arrow.circlepath",
                action: onShowHistory
            )
        }

        if !message.retracted, !message.body.isEmpty {
            Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document", action: onCopy)
        }

        if canForward {
            Button(
                String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"),
                systemImage: "arrowshape.turn.up.right",
                action: onForward
            )
        }

        ChatMarkMenuItems(message: message, canPin: canPin, isPinned: container.config.isPinned, onSelect: onToggleSelection, onTogglePin: onTogglePin)

        if canRetract || canDeleteForMe {
            Divider()
            Button(
                String(localized: "Chat.message.actions.delete", defaultValue: "Delete"),
                systemImage: "trash",
                role: .destructive,
                action: onDelete
            )
        }

        if offersModeration {
            Divider()
            Button(
                String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"),
                systemImage: "trash.slash",
                role: .destructive,
                action: onModerate
            )
        }
    }
}

// MARK: - Derived values
private extension ChatScreenViewMessage {
    /// A file's words are its caption: "Edit caption", or "Add caption" with none.
    var editTitle: String {
        guard message.isCaptioned else { return String(localized: .chatMessageActionsEdit) }
        return message.body.isEmpty
            ? String(localized: "Chat.message.actions.addCaption", defaultValue: "Add caption")
            : String(localized: "Chat.message.actions.editCaption", defaultValue: "Edit caption")
    }

    /// The reaction chips: emoji and count, ours tinted; a tap toggles ours (C5).
    var reactionStrip: some View {
        HStack(spacing: 4) {
            ForEach(message.reactions.keys.sorted(), id: \.self) { emoji in
                let reaction = message.reactions[emoji]
                let count = reaction?.reactors.count ?? 0
                let mine = reaction?.mine ?? false
                if canReact {
                    Button {
                        onReact(emoji)
                    } label: {
                        reactionPill(emoji, count: max(count, mine ? 1 : 0), reactedByMe: mine)
                    }
                    .buttonStyle(.plain)
                } else {
                    reactionPill(emoji, count: max(count, mine ? 1 : 0), reactedByMe: mine)
                }
            }
        }
        .padding(.horizontal, 6)
    }

    func reactionPill(_ emoji: String, count: Int, reactedByMe: Bool) -> some View {
        HStack(spacing: 2) {
            Text(emoji)
                .font(.system(size: 14))
            if count > 0 {
                Text(count.formatted())
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(reactedByMe ? metaColor : SharedStyle.Colors.Text.sub)
            }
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

    var hasReply: Bool {
        !message.replyID.isEmpty || !message.replyBody.isEmpty || message.replyToTimestamp > 0
    }

    var replyPreview: some View {
        ChatReplyPreview(
            author: replyAuthor,
            quotedBody: message.replyBody,
            retracted: false,
            attachments: [],
            kind: message.replyKind,
            accentColor: metaColor,
            action: message.replyID.isEmpty ? nil : onOpenReply
        )
    }

    var isOwn: Bool {
        message.isOutgoing
    }

    var isSelecting: Bool {
        container.config.selection != .off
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
}

// MARK: - Call log row
/// A call that ended, as its history row records it (`content.type == "call"`,
/// C19 / the JS `call-log-row`): the phrase, the duration when it connected.
struct ChatCallLogView: View {
    let call: TackyCallLog
    let date: Date
    let isOwn: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Image(systemName: iconName)
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(ChatMessagePreview.callPhrase(call))
                    .font(SharedStyle.Fonts.body3semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                HStack(spacing: 4) {
                    Text(ChatDateFormatting.timeOfDayFormatter.string(from: date))
                    if call.durationMilliseconds > 0 {
                        Text("·")
                        Text(durationText)
                    }
                }
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .padding(.horizontal, SharedStyle.Padding.medium)
        .padding(.vertical, SharedStyle.Padding.small)
        .materialBackground(cornerRadius: SharedStyle.CornerRadius.default)
    }

    private var iconName: String {
        if call.video { return "video.fill" }
        switch call.state {
        case .missed, .unanswered, .failed: return "phone.down.fill"
        default: return isOwn ? "phone.arrow.up.right" : "phone.arrow.down.left"
        }
    }

    private var iconColor: Color {
        switch call.state {
        case .missed, .failed: return SharedStyle.Colors.Status.red
        case .unanswered, .declined: return SharedStyle.Colors.Status.orange
        case .ended, .otherDevice: return SharedStyle.Colors.Elements.active
        }
    }

    private var durationText: String {
        let seconds = Int(call.durationMilliseconds / 1000)
        let minutes = seconds / 60
        let rest = seconds % 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, rest)
        }
        return String(format: "%d:%02d", minutes, rest)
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
                converter.localTranslation != nil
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

// MARK: - Bubble width
/// The bubble's column: at most `fraction` of the width the row offers it
/// (the list's width less the row's padding and the avatar), as
/// `frame(maxWidth:alignment:)` would be with that maximum. The list's own
/// width, not the screen's: a narrow phone, a resized window on a Mac.
private struct ChatBubbleWidthLayout: Layout {
    /// About 70% of the screen before, now of the room the row leaves.
    static let fraction: CGFloat = 0.75

    let alignment: HorizontalAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else {
            return subview.sizeThatFits(proposal)
        }
        let maxWidth = width * Self.fraction
        let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: proposal.height))
        return CGSize(width: max(maxWidth, size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard let subview = subviews.first else { return }
        let childProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        if alignment == .trailing {
            subview.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: childProposal)
        } else {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: childProposal)
        }
    }
}

private struct ChatBubbleWidth: ViewModifier {
    let isOwn: Bool

    func body(content: Content) -> some View {
        ChatBubbleWidthLayout(alignment: isOwn ? .trailing : .leading) {
            content
        }
    }
}
