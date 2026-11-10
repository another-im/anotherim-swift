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
            if !isOwn {
                avatarGutter
            }
            messageStack
            if isOwn {
                avatarGutter
            } else {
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
    /// The sender's picture in a gutter on the bubble's own side, theirs
    /// at the left and ours at the right, at the foot of a run
    /// (bubble-styles.ts `.gutter`); the rest of the run keeps it empty.
    @ViewBuilder
    var avatarGutter: some View {
        if container.config.reservesAvatarSpace {
            ZStack(alignment: .bottom) {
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
                if isOwn && message.isFailed && !message.retracted {
                    ChatFailedLine(message: message, canRetry: canRetry, onRetry: onRetry)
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

            if container.config.isReadHere {
                ChatReadEye(color: metaColor)
            }

            if message.isEncrypted && !message.retracted {
                Image(systemName: "lock.fill")
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(metaColor)
            }

            if let delivery = MessageDelivery.of(message) {
                // The time's colour and strength, read as delivered: the eye says how far.
                SharedMessageDeliveryIndicator(delivery: delivery, color: metaColor.opacity(0.7))
            }
        }
        .padding(metaPadding)
    }
}

// MARK: - Avatar and menu
private extension ChatScreenViewMessage {
    @ViewBuilder
    var avatarView: some View {
        if isOwn {
            // Ours is the account's picture, in a room too (chat-view.ts
            // `ownInRoom`: not one the room's presence may lack a hash for).
            SharedAvatarView(iconType: avatars.iconType(for: owner, account: owner), iconSize: .extraSmall)
                .task { await avatars.request(owner, account: owner) }
        } else if isGroupChat {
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
            .task { await avatars.request(chat, account: owner) }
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
