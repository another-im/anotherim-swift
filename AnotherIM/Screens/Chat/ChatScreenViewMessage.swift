import SwiftUI
import UIKit

// MARK: - Row
/// One message bubble: the reply quote, the attachments (drawn by
/// `AttachmentBubbleView`, the attachments people's view), the body, the
/// meta row (time, edited, lock, delivery), the reaction chips, and the context menu with the quick reactions.
struct ChatScreenViewMessage: View {
    /// Not observed: each picture follows its own slot (`PeerAvatarView`),
    /// so a picture changing elsewhere redraws no bubble.
    let avatars: AvatarService
    /// The views line's faces are drawn at the screen's scale and in its appearance (`ChatReaderFaces`).
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var viewsFaceSide = ChatReaderFaces.side
    @State private var replySwipeOffset: CGFloat = 0
    @State private var replySwipeArmed = false
    @State private var replySwipeRowWidth: CGFloat = 0

    let owner: BareJID
    let chat: BareJID
    /// The row, with what takes work to read off it worked out once per
    /// configuration of the cell (`$container`), not at every body: a
    /// reply swipe draws the body again at every frame.
    @ChatBubbleRow var container: ChatMessageContainerItem
    let canRetry: Bool
    let canReply: Bool
    let canReact: Bool
    let canEdit: Bool
    let canRetract: Bool
    let canForward: Bool
    let allowsPlaintextFallback: Bool
    /// The reply quote's author line ("You" for our own).
    let replyAuthor: String
    /// Whom a forward is from when the message names no author (`ChatViewModel.forwardedFromName`).
    var forwardSource = ""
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
    /// A reactor's name for the reactions' hover and menu (ChatViewModel.reactorName).
    var reactorName: (String) -> String = { $0 }
    var onMessagePrivately: () -> Void = {}
    var onModerate: () -> Void = {}
    var onOpenAuthor: () -> Void = {}
    /// An address or a mention tapped in the words (`BodyLinks`).
    var onOpenLink: (URL) -> OpenURLAction.Result = { _ in .systemAction }
    /// The views line of our room message's menu: who read it (ChatRoomViews.swift).
    var onShowReaders: () -> Void = {}
    var onAcceptInvite: () -> Void = {}
    var onDeclineInvite: () -> Void = {}
    var onJoinCall: (Bool) -> Void = { _ in }
    var onDeclineCall: () -> Void = {}
    /// A logged call's telephone: whether it is there and rings (ChatCallLogRow.swift).
    var callBack: ChatCallBack = .none
    /// "Edit history": the earlier forms libtacky kept (`has_history`).
    var onShowHistory: () -> Void = {}
    /// "View XML": the stanza libtacky stored (MessageXMLSheet.swift).
    var onViewXML: () -> Void = {}
    /// Pin / Unpin, for this account and for both or everyone (ChatPins.swift).
    var pins = ChatPinMenu()
    var onPin: (Bool) -> Void = { _ in }
    var onUnpin: (Bool) -> Void = { _ in }
    /// The menu's Select, and a tap on the row in selection mode: picks or unpicks it.
    var onToggleSelection: () -> Void = {}
    /// Report… its author (ReportSheet.swift): someone else's message only.
    var canReport = false
    var onReport: () -> Void = {}
    /// The row the reply quotes, where the window holds it: its thumbnail
    /// for the quote (`ChatViewModel.replyTarget`).
    var replyTarget: TackyMessage?

    private var message: TackyMessage { container.message }

    var body: some View {
        // Selection's circle at the row's far end, after ours and theirs
        // alike (message-row.ts `.pick`).
        HStack(alignment: .bottom, spacing: SharedStyle.Space.x4) {
            if isOwn {
                Spacer(minLength: 0)
            } else {
                avatarGutter
            }
            messageStack
            if isOwn {
                avatarGutter
            } else {
                Spacer(minLength: 0)
            }
            ChatSelectionCircle(mark: container.config.selection)
        }
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Bubble.rowPadding)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .offset(x: replySwipeOffset)
        .background(alignment: .trailing) {
            if canSwipeToReply {
                replySwipeIndicator
            }
        }
        .contentShape(Rectangle())
        .modifier(ChatMacDoubleClickReply(isEnabled: canSwipeToReply, onReply: onReply))
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.width
        } action: { width in
            replySwipeRowWidth = width
        }
        .gesture(
            ChatReplyPanGesture(
                isEnabled: canSwipeToReply,
                rowWidth: replySwipeRowWidth,
                onChanged: { distance in
                    replySwipeOffset = -min(distance, 60)
                    replySwipeArmed = distance >= 44
                },
                onEnded: { shouldReply in
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        replySwipeOffset = 0
                        replySwipeArmed = false
                    }
                    if shouldReply, canSwipeToReply {
                        onReply()
                    }
                }
            )
        )
        .sensoryFeedback(.selection, trigger: replySwipeArmed) { previousValue, currentValue in
            !previousValue && currentValue
        }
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
        VStack(alignment: isOwn ? .trailing : .leading, spacing: SharedStyle.Space.x2) {
            if let call = message.call {
                ChatCallLogRow(call: call, date: message.date, isRoom: isGroupChat, isSelecting: isSelecting, callBack: callBack)
            } else {
                bubbleView
                if isOwn && message.isFailed && !message.retracted {
                    ChatFailedLine(message: message, canRetry: canRetry, onRetry: onRetry)
                }
            }
        }
    }

    var bubbleView: some View {
        bubbleSurface
            .modifier(ChatBubbleWidth(isOwn: isOwn))
    }

    /// anotherim-js's order: the nick, the forward's line, the quote, the
    /// content, then one foot line with the meta and the reactions. A
    /// sticker has no bubble: its time on an accent pill over the
    /// picture's corner, and only its reactions under it.
    var bubbleSurface: some View {
        ChatBubbleColumn {
            senderNameView
            ChatBubbleColumn(spacing: SharedStyle.Space.x4) {
                if message.isForward && !message.retracted {
                    forwardHeader
                }
                if hasReply && !message.retracted {
                    replyPreview
                        .layoutValue(key: ChatBubbleFoot.self, value: true)
                }
                messageContent
            }
            .padding(contentPadding)
            .overlay(alignment: .bottomTrailing) {
                if isSticker {
                    stickerMeta
                }
            }
            if !isSticker || !reactionKinds.isEmpty {
                footLine
                    .layoutValue(key: ChatBubbleFoot.self, value: true)
            }
        }
        .background(isSticker ? AnyShapeStyle(Color.clear) : bubbleBackground)
        .clipShape(ChatMessageBubble())
        .contentShape(ChatMessageBubble())
        // One element for VoiceOver: the sender, the words, the time and
        // the marks (edited, pinned, read, encrypted, delivered) in the
        // order drawn; the buttons inside it become its actions.
        .accessibilityElement(children: .combine)
        .contextMenu {
            if !isSelecting {
                menuView
            }
        }
    }

    var replySwipeIndicator: some View {
        Image(systemName: "arrowshape.turn.up.left.fill")
            .font(SharedStyle.Fonts.subheadline)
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
            .padding(.trailing, SharedStyle.Space.x6)
            .accessibilityHidden(true)
    }

    var canSwipeToReply: Bool {
        canReply && !isSelecting && message.call == nil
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
                .font(SharedStyle.Fonts.messageSender)
                .foregroundStyle(authors.color(forNick: message.nick) ?? SharedStyle.Colors.Chat.inboundAttr.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, SharedStyle.Bubble.side)
                .padding(.top, SharedStyle.Bubble.top)
        }
    }

    /// C7: "Forwarded from <author>, <date>"; a bare `forward_from` is named as a reply header is.
    var forwardHeader: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: "arrowshape.turn.up.right")
            Text(forwardText(when: $container.forwardWhen))
                .lineLimit(2)
        }
        .font(SharedStyle.Fonts.messageMeta)
        .foregroundStyle(metaColor)
    }

    func forwardText(when: String?) -> String {
        let author: String
        if !message.forwardAuthor.isEmpty {
            author = message.forwardAuthor
        } else if !forwardSource.isEmpty {
            author = forwardSource
        } else {
            let from = message.forwardFrom
            let bare = JIDText.bare(from).lowercased()
            author = bare == owner.rawValue ? String(localized: .chatMessageYou) : JIDText.localpart(bare)
        }
        if let when {
            return String(localized: "Chat.message.forwardedFromWithDate", defaultValue: "Forwarded from \(author), \(when)")
        }
        return String(localized: "Chat.message.forwardedFrom", defaultValue: "Forwarded from \(author)")
    }

    @ViewBuilder
    var messageContent: some View {
        if message.retracted {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x4) {
                Image(systemName: "trash")
                    .font(SharedStyle.Fonts.caption)
                Text(tombstoneText)
                    .font(SharedStyle.Fonts.subheadline)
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
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                        AttachmentBubbleView(attachment: attachment, message: message, owner: owner, chat: chat)
                    }
                }
            }
            // A sticker's words are its name, the picture's alt, not a body.
            if !message.body.isEmpty && !isSticker {
                ChatMessageBodyText(plain: $container.bodyText, styled: $container.styledBody, color: metaColor, rule: ruleColor)
                    .tint(isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active)
                    .environment(\.openURL, OpenURLAction(handler: onOpenLink))
            } else if message.attachments.isEmpty {
                Text(fallbackText)
                    .font(SharedStyle.Fonts.messageText)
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
        guard !moderator.isEmpty else { return message.retractedWords }
        let who = RoomAddress.nick(ofOccupant: moderator) ?? moderator
        let base = String(localized: "Rooms.message.moderated", defaultValue: "Deleted by moderator \(who)")
        let reason = message.moderationReason
        return reason.isEmpty ? base : "\(base): \(reason)"
    }

    var mentionsMe: Bool {
        isGroupChat && message.mentionsMe
    }

    /// A styled quotation's rule: the accent, our own bubble's words' colour on it.
    var ruleColor: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active
    }

    /// Read from the authors model, so a demotion takes the item off rows
    /// already on screen (a cell is configured once, §0 p. 2).
    var offersModeration: Bool {
        guard isGroupChat else { return canModerate }
        return authors.canModerate && !isOwn && message.isLiveWords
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
    /// The meta at the bubble's right for ours and its left for theirs,
    /// the reactions' pill at the other end (message-row.ts `.reaction-foot`).
    var footLine: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if isOwn {
                reactionsPill
                Spacer(minLength: 0)
                if !isSticker { metaRow }
            } else {
                if !isSticker { metaRow }
                Spacer(minLength: 0)
                reactionsPill
            }
        }
        .padding(metaPadding)
    }

    @ViewBuilder var reactionsPill: some View {
        if !reactionKinds.isEmpty {
            ChatReactionsPill(kinds: reactionKinds, canReact: canReact, tint: metaColor, onReact: onReact, reactorName: reactorName)
        }
    }

    /// A sticker's time and marks on the accent, over its corner (the
    /// user, 2026-10-25, of Telegram's sticker); always shown, as on a
    /// screen with no hover in anotherim-js.
    var stickerMeta: some View {
        metaRow
            .padding(SharedStyle.Label.badge)
            .background(SharedStyle.Colors.Elements.activeFill.opacity(0.9), in: Capsule())
            .padding(SharedStyle.Space.x6)
    }

    var metaRow: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Text(ChatDateFormatting.timeOfDayFormatter.string(from: message.date))
                .font(SharedStyle.Fonts.messageMeta)
                .foregroundStyle(metaTint)
                .opacity(0.7)

            // A live location's moves are corrections of its row: no "edited" for them.
            if message.edited && !message.retracted && message.location == nil {
                Text(String(localized: .chatMessageEdited))
                    .font(SharedStyle.Fonts.messageMeta)
                    .foregroundStyle(metaTint)
                    .opacity(0.7)
            }

            if container.config.isPinned {
                ChatPinGlyph(color: metaTint)
            }

            if message.isDisappearing && !message.retracted {
                ChatTimerPie(ttl: message.ttl, expiresAt: message.expiresAt, color: metaTint)
            }

            if message.isEncrypted && !message.retracted {
                Image(systemName: "lock.fill")
                    .font(SharedStyle.Fonts.messageMeta)
                    .foregroundStyle(metaTint)
                    .accessibilityLabel(String(localized: "Chat.message.encrypted", defaultValue: "Encrypted"))
            }

            if let delivery = MessageDelivery.of(message) {
                // Faint until read, the read pair at full strength: the pair
                // says "Read by N", and its menu who.
                SharedMessageDeliveryIndicator(
                    delivery: delivery,
                    color: metaTint.opacity(SharedMessageDeliveryIndicator.unreadOpacity(contrast)),
                    readColor: metaTint,
                    readBy: container.config.readBy
                )
            }
        }
    }
}

// MARK: - Avatar and menu
private extension ChatScreenViewMessage {
    @ViewBuilder
    var avatarView: some View {
        if isOwn {
            // Ours is the account's picture, in a room too (chat-view.ts
            // `ownInRoom`: not one the room's presence may lack a hash for).
            PeerAvatarView(avatars: avatars, jid: owner, account: owner, iconSize: .extraSmall)
        } else if isGroupChat {
            // A room author: their own avatar where the room shows their JID, else letters by nick.
            if let jid = authors.realJID(forNick: message.nick) {
                PeerAvatarView(avatars: avatars, jid: jid, account: owner, iconSize: .extraSmall, letterSource: message.nick)
                    .onTapGesture(perform: onOpenAuthor)
            } else if let key = authors.letterKey(forNick: message.nick) {
                SharedAvatarView(iconType: .charCircle(key), iconSize: .extraSmall, letterSource: message.nick)
                    .onTapGesture(perform: onOpenAuthor)
            }
        } else {
            PeerAvatarView(avatars: avatars, jid: chat, account: owner, iconSize: .extraSmall)
        }
    }

    @ViewBuilder
    var menuView: some View {
        if canReact {
            ChatQuickReactions(mine: Set(reactionKinds.filter(\.mine).map(\.emoji)), onReact: onReact, onMore: onMoreReactions)
        }

        // Our message, in a room or a 1:1 chat: how many read it and a few
        // faces, a tap who (room-views.ts `viewsHead`); none with no reader.
        if isOwn, !container.config.readBy.isEmpty {
            Section {
                ChatViewsMenuHead(readBy: container.config.readBy, picture: viewsPicture, action: onShowReaders)
            }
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

        ChatMarkMenuItems(message: message, pins: pins, onSelect: onToggleSelection, onPin: onPin, onUnpin: onUnpin)

        Button(String(localized: "Chat.message.actions.viewXML", defaultValue: "View XML"), systemImage: "chevron.left.forwardslash.chevron.right", action: onViewXML)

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

        if canReport {
            Divider()
            Button(String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", action: onReport)
        }
    }
}

// MARK: - Derived values
private extension ChatScreenViewMessage {
    /// The views line's faces, drawn once for the faces they are.
    var viewsPicture: UIImage {
        let faces = container.config.readBy.faces.compactMap {
            ChatReaderFace.of($0, authors: authors, avatars: avatars, owner: owner)
        }
        return ChatReaderFaces.image(faces, side: viewsFaceSide, scale: displayScale, colorScheme: colorScheme)
    }

    /// A file's words are its caption: "Edit caption", or "Add caption" with none.
    var editTitle: String {
        guard message.isCaptioned else { return String(localized: .chatMessageActionsEdit) }
        return message.body.isEmpty
            ? String(localized: "Chat.message.actions.addCaption", defaultValue: "Add caption")
            : String(localized: "Chat.message.actions.editCaption", defaultValue: "Edit caption")
    }

    var hasReply: Bool {
        !message.replyID.isEmpty || !message.replyBody.isEmpty || message.replyToTimestamp > 0
    }

    /// The quote: the target's thumbnail where the window holds the target
    /// and libtacky says it is a file, so the square is there either way
    /// and the row keeps the height it was measured at.
    var replyPreview: some View {
        ChatReplyPreview(
            author: replyAuthor,
            quotedBody: message.replyBody,
            retracted: false,
            attachments: message.replyKind.isEmpty ? [] : replyTarget?.attachments ?? [],
            kind: message.replyKind,
            accentColor: replyAccent,
            textColor: metaColor,
            action: message.replyID.isEmpty ? nil : onOpenReply
        )
    }

    /// The quote's bar and name: ours on our bubble, else the quoted
    /// room-mate's nick colour, else the accent (Telegram's).
    var replyAccent: Color {
        if isOwn { return SharedStyle.Colors.Chat.outboundQuote }
        if isGroupChat, let nick = RoomAddress.nick(ofOccupant: message.replyAuthorJID), let color = authors.color(forNick: nick) {
            return color
        }
        return SharedStyle.Colors.Elements.active
    }

    /// A logged call's side is its direction: libtacky's `is_outgoing` is false on every one.
    var isOwn: Bool {
        message.call.map(\.outgoing) ?? message.isOutgoing
    }

    /// A sticker (XEP-0449), drawn without a bubble.
    var isSelecting: Bool {
        container.config.selection != .off
    }

    /// The meta line's colour: white on a sticker's accent pill.
    var metaTint: Color {
        isSticker ? SharedStyle.Colors.Text.white : metaColor
    }

    var isSticker: Bool {
        $container.isSticker
    }

    var reactionKinds: [ChatReactionKind] {
        $container.reactionKinds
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
        if isSticker { return EdgeInsets() }
        return .init(
            top: container.config.showsSenderName ? SharedStyle.Bubble.topUnderName : SharedStyle.Bubble.top,
            leading: SharedStyle.Bubble.side,
            bottom: SharedStyle.Bubble.gap,
            trailing: SharedStyle.Bubble.side
        )
    }

    var metaPadding: EdgeInsets {
        .init(top: 0, leading: SharedStyle.Bubble.side, bottom: SharedStyle.Bubble.bottom, trailing: SharedStyle.Bubble.side)
    }
}

// MARK: - Worked out once per row
/// A bubble's row and what its body reads off it more than once or at a
/// cost: whether it is a sticker, its reaction kinds, its words with the
/// mentions marked and in their styled pieces, the forward's date in words.
@MainActor
@propertyWrapper
struct ChatBubbleRow {
    struct Derived {
        let isSticker: Bool
        let reactionKinds: [ChatReactionKind]
        let bodyText: AttributedString
        /// The XEP-0393 tree in pieces (`MessageStyling`), nil where the row has none.
        let styledBody: [StyledPiece]?
        let forwardWhen: String?
    }

    let wrappedValue: ChatMessageContainerItem
    let projectedValue: Derived

    init(wrappedValue: ChatMessageContainerItem) {
        self.wrappedValue = wrappedValue
        let message = wrappedValue.message
        // Our own bubble is the accent in Night: a mention on it in the bubble's words' colour.
        let mentionTint = message.isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active
        let words = message.isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
        let ink = StyledInk(marker: words.opacity(0.55), mention: mentionTint, underlinesLinks: message.isOutgoing)
        let mentions = message.mentions + wrappedValue.config.nickMentions
        // a search hit's words are marked on its plain text, as the styled pieces carry no ranges
        let matches = wrappedValue.config.searchMatches
        let plain = BodyLinks.plain(message.body, mentions: mentions, ink: ink)
        projectedValue = Derived(
            isSticker: !message.retracted && message.attachments.contains(where: \.isSticker),
            reactionKinds: message.retracted ? [] : ChatReactionKind.kinds(message.reactions),
            bodyText: matches.isEmpty ? plain : BodyLinks.marked(plain, body: message.body, ranges: matches),
            styledBody: matches.isEmpty ? MessageStyling.blocks(of: message).map { blocks in
                MessageStyling.pieces(
                    blocks,
                    mentions: MessageStyling.mentionWords(message.body, mentions: mentions),
                    ink: ink,
                    lead: message.raw["me"].boolValue ? "/me " : ""
                )
            } : nil,
            forwardWhen: message.isForward && message.forwardDate > 0
                ? Date(timeIntervalSince1970: TimeInterval(message.forwardDate)).formatted(date: .abbreviated, time: .shortened)
                : nil
        )
    }
}
