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
    let onRetract: () -> Void
    let onPlaintextFallback: () -> Void
    let onCopy: () -> Void
    // Group chats (GROUPCHATS-SPEC.md §5.4). Names, colours and avatars come
    // from the authors model, never through the row's config (§0 p. 2).
    @ObservedObject var authors: RoomAuthorsModel = RoomAuthorsModel.none
    var isGroupChat = false
    var canModerate = false
    var canMessagePrivately = false
    var onMention: () -> Void = {}
    var onMessagePrivately: () -> Void = {}
    var onModerate: () -> Void = {}
    var onOpenAuthor: () -> Void = {}
    var onAcceptInvite: () -> Void = {}
    var onDeclineInvite: () -> Void = {}
    var onJoinCall: (Bool) -> Void = { _ in }
    var onDeclineCall: () -> Void = {}
    /// Pin or unpin for this account (anotherim-js's message menu); nil where there is nothing to pin.
    var onTogglePin: (() -> Void)?
    /// The layout's bubbles (ChatPaneStyle); handed in, since a list cell's hosting does not carry the environment.
    var style: ChatPaneStyle = .mobile

    private var message: TackyMessage { container.message }

    var body: some View {
        rowContent
            .padding(.horizontal, style.rowInset)
            .padding(.top, container.config.joinsPrevious ? style.groupedSpacing : style.groupSpacing)
            .padding(.bottom, style.rowBottomPadding)
            .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .background(
            container.config.isHighlighted
                ? SharedStyle.Colors.Elements.active.opacity(0.14)
                : (mentionsMe ? SharedStyle.Colors.Elements.active.opacity(0.06) : Color.clear)
        )
        .animation(.easeOut(duration: 0.4), value: container.config.isHighlighted)
    }
}

// MARK: - Layout
private extension ChatScreenViewMessage {
    @ViewBuilder
    var rowContent: some View {
        if let call = message.call, style.plainSystemRows {
            // A call is a fact about the chat, not something said: Signal's centred line.
            ChatCallLogView(call: call, date: message.date, isOwn: isOwn, plain: true)
                .frame(maxWidth: .infinity)
        } else {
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
        }
    }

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
        .modifier(BubbleWidthLimit(fraction: style.bubble.maxWidthFraction, cap: maxWidth, isOwn: isOwn))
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
            .overlay(alignment: .bottomTrailing) {
                if metaIsInline {
                    // Over the room the body's last line keeps for it (metaReserve).
                    metaRow
                }
            }
            if !metaIsInline {
                metaRow
                    .frame(maxWidth: style.bubble.inlineMeta ? .infinity : nil, alignment: .trailing)
            }
        }
        .background(bubbleBackground)
        .clipShape(bubbleShape)
        .contentShape(bubbleShape)
        .contextMenu {
            menuView
        }
    }

    var bubbleShape: ChatMessageBubble {
        ChatMessageBubble(isOwn: isOwn, cornerRadius: style.bubble.cornerRadius, hasTail: style.bubble.hasTail)
    }

    /// Signal's time and ticks at the foot of the words' last line, where
    /// the layout has them and there are words to end with; otherwise the
    /// meta takes a row of its own.
    var metaIsInline: Bool {
        style.bubble.inlineMeta && !message.retracted && message.invite == nil && message.callInvite == nil && !message.body.isEmpty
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
                .padding(.leading, style.bubble.horizontalPadding)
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
            .foregroundStyle(isOwn && style.bubble.outgoingInk != nil ? metaColor : SharedStyle.Colors.Chat.systemText)
        } else if let invite = message.invite {
            RoomInviteCard(invite: invite, isOwn: isOwn, onAccept: onAcceptInvite, onDecline: onDeclineInvite)
        } else if let callInvite = message.callInvite {
            RoomCallInviteCard(invite: callInvite, isOwn: isOwn, onJoin: onJoinCall, onDecline: onDeclineCall)
        } else {
            if !message.attachments.isEmpty {
                VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                        AttachmentBubbleView(attachment: attachment, message: message, owner: owner, chat: chat)
                    }
                }
            }
            if !message.body.isEmpty {
                bodyText
                    .font(style.bubble.bodyFont)
                    .foregroundStyle(bodyInk)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
                    .textSelection(.enabled)
            } else if message.attachments.isEmpty {
                Text(fallbackText)
                    .font(style.bubble.bodyFont)
                    .foregroundStyle(SharedStyle.Colors.Chat.systemText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(nil)
            }
        }
    }

    /// The words, and with an inline meta a clear run after them as wide
    /// as the meta, so the last line leaves it room (Signal's trick).
    var bodyText: Text {
        let words = Text(message.mentions.isEmpty ? AttributedString(message.body) : MentionText.attributed(message.body, mentions: message.mentions, tint: SharedStyle.Colors.Elements.active))
        guard metaIsInline else { return words }
        return words + Text(metaReserve).font(style.bubble.metaFont).foregroundStyle(Color.clear)
    }

    /// As wide as metaRow: an en space, the time and "edited" in its font, an em per glyph.
    var metaReserve: String {
        var reserve = "\u{2002}\u{2002}" + ChatDateFormatting.timeOfDayFormatter.string(from: message.date)
        if message.edited { reserve += "\u{2002}" + String(localized: .chatMessageEdited) }
        let glyphs = (message.isEncrypted ? 1 : 0) + (container.config.isPinned ? 1 : 0) + (isOwn ? 2 : 0)
        reserve += String(repeating: "\u{2003}", count: glyphs)
        return reserve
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
        isGroupChat && authors.mentionsMe(message)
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
                .font(style.bubble.metaFont)
                .foregroundStyle(metaColor)
                .opacity(0.7)

            if message.edited && !message.retracted {
                Text(String(localized: .chatMessageEdited))
                    .font(style.bubble.metaFont)
                    .foregroundStyle(metaColor)
                    .opacity(0.7)
            }

            if message.isEncrypted && !message.retracted {
                Image(systemName: "lock.fill")
                    .font(style.bubble.metaFont)
                    .foregroundStyle(metaColor)
            }

            if container.config.isPinned {
                Image(systemName: "pin.fill")
                    .font(style.bubble.metaFont)
                    .foregroundStyle(metaColor)
                    .accessibilityLabel(String(localized: "Chat.message.pinned", defaultValue: "Pinned"))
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
            Button(String(localized: .chatMessageActionsEdit), systemImage: "pencil", action: onEdit)
        }

        if !message.retracted, !message.body.isEmpty {
            Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document", action: onCopy)
        }

        if let onTogglePin {
            Button(
                container.config.isPinned
                    ? String(localized: "Chat.message.actions.unpin", defaultValue: "Unpin")
                    : String(localized: "Chat.message.actions.pin", defaultValue: "Pin"),
                systemImage: container.config.isPinned ? "pin.slash" : "pin",
                action: onTogglePin
            )
        }

        if canForward {
            Button(
                String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"),
                systemImage: "arrowshape.turn.up.right",
                action: onForward
            )
        }

        if canRetract {
            Divider()
            Button(
                String(localized: "Chat.message.actions.delete", defaultValue: "Delete"),
                systemImage: "trash",
                role: .destructive,
                action: onRetract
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
            accentColor: isOwn ? bodyInk : SharedStyle.Colors.Elements.active,
            quoteInk: isOwn ? metaColor : SharedStyle.Colors.Text.sub,
            action: message.replyID.isEmpty ? nil : onOpenReply
        )
    }

    var isOwn: Bool {
        message.isOutgoing
    }

    /// 70% of a phone's width; on a desk the layout's share of the row
    /// (BubbleWidthLimit), never past its cap.
    var maxWidth: CGFloat {
        style.bubble.maxWidthFraction == nil ? min(UIScreen.main.bounds.width * 0.70, style.bubble.maxWidth) : style.bubble.maxWidth
    }

    var metaColor: Color {
        if isOwn {
            return style.bubble.outgoingInk.map { $0.opacity(0.8) } ?? SharedStyle.Colors.Chat.outboundAttr
        }
        return style.bubble.incomingMeta ?? SharedStyle.Colors.Chat.inboundAttr
    }

    var bodyInk: Color {
        isOwn ? style.bubble.outgoingInk ?? SharedStyle.Colors.Text.main : SharedStyle.Colors.Text.main
    }

    var bubbleBackground: AnyShapeStyle {
        if isOwn, let fill = style.bubble.outgoingFill {
            return AnyShapeStyle(fill)
        }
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

        return AnyShapeStyle(style.bubble.incomingFill)
    }

    var contentPadding: EdgeInsets {
        let bubble = style.bubble
        let bottom: CGFloat
        if bubble.inlineMeta {
            // The meta inline sits in this padding's corner; a row of its own adds its own.
            bottom = metaIsInline ? bubble.verticalPadding : 2
        } else {
            bottom = 6
        }
        return .init(
            top: container.config.showsSenderName ? 4 : bubble.verticalPadding,
            leading: bubble.horizontalPadding,
            bottom: bottom,
            trailing: bubble.horizontalPadding
        )
    }

    var metaPadding: EdgeInsets {
        let bubble = style.bubble
        guard bubble.inlineMeta else {
            return .init(top: 0, leading: 10, bottom: 8, trailing: 10)
        }
        return .init(top: 0, leading: bubble.horizontalPadding, bottom: bubble.verticalPadding, trailing: bubble.horizontalPadding)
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
