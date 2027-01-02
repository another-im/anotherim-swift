import SwiftUI
import UIKit

/// One message's row: the sender's picture in the gutter at the foot of a run, the bubble at its side (or a logged
/// call), the failed line, and selection's circle at the row's far end. A leftward swipe anywhere on the row
/// answers it, the whole row riding with the finger (style guide 4б); a long press on the bubble lifts it with its
/// own menu (4в8); in selection mode a tap anywhere picks it. The row is configured once per change of its cell:
/// what it shows comes in as values and acts, nothing in it is observed but a room's authors and its corners.
struct ChatMessageRow: View {
    /// not observed: each picture follows its own slot (`PeerAvatarView`), so a picture changing elsewhere redraws
    /// no bubble
    let avatars: AvatarService
    @State private var pull: CGFloat = 0
    @State private var isArmed = false
    /// a spoiler the reader asked to see; hidden again when the row is drawn anew
    @State private var spoilerShown = false
    @Environment(\.scrollEngineRowResized) private var rowResized
    /// the words with their spoilers shown, once the reader tapped one; hidden again when the words change
    @State private var shownWords: (plain: AttributedString, styled: [StyledPiece]?)?

    let owner: BareJID
    let chat: BareJID
    /// the row, with what takes work to read off it worked out once per configuration (`$container`)
    @ChatBubbleRow var container: ChatMessageContainerItem
    let canRetry: Bool
    let canReply: Bool
    let canReact: Bool
    let canEdit: Bool
    let canRetract: Bool
    let canForward: Bool
    let allowsPlaintextFallback: Bool
    /// the reply quote's author line ("You" for our own)
    let replyAuthor: String
    let onRetry: () -> Void
    var onUnblock: () -> Void = {}
    var longWays = ChatLongWays()
    let onReply: () -> Void
    let onOpenReply: () -> Void
    let onReact: (String) -> Void
    let onEdit: () -> Void
    let onForward: () -> Void
    /// Delete was asked; the screen asks whether for everyone (ours retracted, another's moderated) or for us
    let onDelete: () -> Void
    let onPlaintextFallback: () -> Void
    let onCopy: () -> Void
    /// our failed message's Delete: off this device at once, nothing asked, since it never left it
    var onDeleteHere: () -> Void = {}
    /// a room's names, colours and pictures come from its authors model, never through the row's config
    @ObservedObject var authors: RoomAuthorsModel = RoomAuthorsModel.none
    var isGroupChat = false
    var canModerate = false
    /// `message delete`: off this device, offered beside a retraction
    var canDeleteForMe = false
    /// the full reactions' clock and skin tone, for the menu's triangle; a menu without them remembers nothing
    var emoji: EmojiPreferences?
    /// a reactor's name for the reactions' hover and menu (ChatViewModel.reactorName)
    var reactorName: (String) -> String = { $0 }
    var onOpenAuthor: () -> Void = {}
    /// an address or a mention tapped in the words (`BodyLinks`)
    var onOpenLink: (URL) -> OpenURLAction.Result = { _ in .systemAction }
    /// our message's readers and reactors as one list, worked out as the menu opens
    var seenBy: () -> ChatSeenBy = { .none }
    /// a line of the seen list in a room's menu: that person's card; nil in a 1:1 chat, whose line opens nothing
    var onOpenReader: ((ChatRoomReader) -> Void)?
    var onAcceptInvite: () -> Void = {}
    var onDeclineInvite: () -> Void = {}
    var onJoinCall: (Bool) -> Void = { _ in }
    var onDeclineCall: () -> Void = {}
    /// a logged call's telephone: whether it is there and rings
    var callBack: ChatCallBack = .none
    /// "Edit history": the earlier forms libtacky kept (`has_history`)
    var onShowHistory: () -> Void = {}
    /// "View XML": the stanza libtacky stored
    var onViewXML: () -> Void = {}
    /// Pin / Unpin, for this account and for both or everyone
    var pins = ChatPinMenu()
    var onPin: (Bool) -> Void = { _ in }
    /// every pin ours to take away; a shared one asked about first
    var onUnpin: () -> Void = {}
    /// the picture of a message of one, fetched first when it is not here
    var onCopyImage: () -> Void = {}
    /// the menu's Select, and a tap on the row in selection mode: picks or unpicks it
    var onToggleSelection: () -> Void = {}
    /// Report… its author: someone else's message only
    var canReport = false
    var onReport: () -> Void = {}
    /// what the menu offers of hiding a room message's sender, asked as it opens
    var hiding: () -> ChatHideMenu = { .none }
    var onHide: (ChatHideAct) -> Void = { _ in }
    /// the row the reply quotes, where the window holds it: its thumbnail for the quote
    var replyTarget: TackyMessage?
    /// the bubble's corners, observed: a neighbour's row coming or going redraws them without the list
    var join = ChatBubbleJoin.none
    /// a message of one file: its acts by the state its bubble last showed, asked as the menu opens
    var fileEntries: () -> [KitMenuEntry] = { [] }
    /// a button under the bubble pressed, a reply under it chosen (XEP-0439)
    var onAction: (TackyTypes.QuickAction) -> Void = { _ in }
    var onResponse: (TackyTypes.QuickResponse) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .bubbleFoot, spacing: SharedStyle.Bubble.gutterGap) {
            if isOwn {
                Spacer(minLength: 0)
            } else {
                gutter
            }
            column
            if isOwn {
                gutter
            } else {
                Spacer(minLength: 0)
            }
            ChatSelectionCircle(mark: config.selection)
        }
        .padding(.horizontal, SharedStyle.Bubble.edge)
        .padding(.bottom, SharedStyle.Bubble.rowGap(joined: container.joins.below))
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .offset(x: -min(pull, Self.pullLimit))
        .background(alignment: .trailing) {
            if canSwipeToReply { replyArrow }
        }
        // what was hidden is another height: the list measures the row again
        .onChange(of: spoilerShown) { rowResized() }
        .background(wash)
        .contentShape(Rectangle())
        .gesture(ChatReplyPanGesture(isEnabled: canSwipeToReply, onChanged: pulled, onEnded: released))
        .modifier(ChatMacDoubleClickReply(isEnabled: canSwipeToReply, onReply: onReply))
        .sensoryFeedback(.selection, trigger: isArmed) { was, now in !was && now }
        .animation(.easeOut(duration: SharedStyle.Motion.slow), value: config.isHighlighted)
        .modifier(ChatSelectionTap(mark: config.selection, message: message, action: onToggleSelection))
    }

    /// the row goes no further than this with the finger; the answer is armed at `ChatReplySwipeRule`'s 44
    static let pullLimit: CGFloat = 60
    static let pullTrigger: CGFloat = 44

    private func pulled(_ distance: CGFloat) {
        pull = distance
        isArmed = distance >= Self.pullTrigger
    }

    private func released(_ answers: Bool) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            pull = 0
            isArmed = false
        }
        if answers, canSwipeToReply { onReply() }
    }
}

// MARK: - Parts

private extension ChatMessageRow {
    @ViewBuilder
    var column: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: SharedStyle.Space.x2) {
            if let call = message.call {
                ChatCallLogRow(call: call, date: message.date, isRoom: isGroupChat, isSelecting: isSelecting, callBack: callBack)
            } else if config.isHidden {
                ChatBubbleWidth(isOwn: isOwn, beside: SharedStyle.Bubble.beside(isSelecting: isSelecting)) {
                    folded
                        .modifier(ChatBubbleHold(isEnabled: !isSelecting, trailing: false, entries: { foldedEntries }, lifted: { folded }))
                }
            } else {
                ChatBubbleWidth(isOwn: isOwn, beside: SharedStyle.Bubble.beside(isSelecting: isSelecting)) {
                    ChatQuickColumn {
                        bubble
                            .modifier(ChatBubbleHold(isEnabled: !isSelecting, trailing: isOwn, entries: { menuEntries }, lifted: { bubble }))
                        if ChatQuickResponses.offers(message, isRoom: isGroupChat) {
                            ChatQuickStrip(message: message, isRoom: isGroupChat, mark: config.quick, onAction: onAction, onResponse: onResponse)
                        }
                    }
                }
                if isOwn && message.isFailed && !message.retracted {
                    ChatFailedLine(
                        message: message, isBlocked: config.isRefusedByBlock, isOpenRoom: config.isRefusedByOpenRoom,
                        isHeldByLobby: config.isHeldByLobby, longWays: longWays, canRetry: canRetry, onRetry: onRetry, onUnblock: onUnblock
                    )
                }
            }
        }
    }

    /// the sender's picture at the foot of a run, on the bubble's side; the rest of the run keeps it empty
    @ViewBuilder
    var gutter: some View {
        if config.reservesAvatarSpace {
            ZStack(alignment: .bottom) {
                if config.showsAvatar { avatar }
            }
            .frame(width: SharedListRowIconSize.extraSmall.size)
        }
    }

    @ViewBuilder
    var avatar: some View {
        if isOwn {
            // ours is the account's picture, in a room too
            PeerAvatarView(avatars: avatars, jid: owner, account: owner, iconSize: .extraSmall)
        } else if isGroupChat {
            Group {
                if let jid = authors.realJID(forNick: message.nick) {
                    PeerAvatarView(avatars: avatars, jid: jid, account: owner, iconSize: .extraSmall, letterSource: message.nick)
                } else if let key = authors.letterKey(forNick: message.nick) {
                    SharedAvatarView(iconType: .charCircle(key), iconSize: .extraSmall, letterSource: message.nick)
                }
            }
            .onTapGesture(perform: onOpenAuthor)
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Rooms.message.author", defaultValue: "About \(message.nick)"))
            .accessibilityAddTraits(.isButton)
        } else {
            PeerAvatarView(avatars: avatars, jid: chat, account: owner, iconSize: .extraSmall)
        }
    }

    var replyArrow: some View {
        let progress = min(1, pull / Self.pullTrigger)
        return Image(systemName: "arrowshape.turn.up.left.fill")
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(isArmed ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
            .frame(width: SharedStyle.Space.x32, height: SharedStyle.Space.x32)
            .background(SharedStyle.Colors.Elements.inactive.opacity(0.12), in: Circle())
            .opacity(progress)
            .scaleEffect(0.75 + progress * 0.25)
            .padding(.trailing, SharedStyle.Space.x8)
            .accessibilityHidden(true)
    }

    /// a jump's landing, a picked row, a group's mention of us, a read message changed since
    var wash: Color {
        if config.isHighlighted { return SharedStyle.Colors.Elements.active.opacity(0.14) }
        if config.selection == .picked { return SharedStyle.Colors.Elements.active.opacity(0.05) }
        if (isGroupChat && message.mentionsMe) || message.unreadAgain || config.staysEdited { return SharedStyle.Colors.Elements.active.opacity(0.06) }
        return .clear
    }

    var canSwipeToReply: Bool {
        canReply && !isSelecting && message.call == nil && !config.isHidden
    }
}

// MARK: - Bubble

extension ChatMessageRow {
    /// the sender's name in a group, the forward's line, the quote, the content, and the foot with the marks and the
    /// reactions; a sticker has no bubble, its marks on a pill over its corner
    var bubble: some View {
        ChatBubbleColumn {
            senderName(on: isSticker ? .chat : .bubble)
            if showsForward {
                forwardLine
                    .padding(.horizontal, isSticker ? 0 : SharedStyle.Bubble.side)
                    .padding(.top, isSticker ? 0 : isNamed ? SharedStyle.Bubble.underName : SharedStyle.Bubble.top)
            }
            if showsQuote {
                quote
                    .padding(.horizontal, isSticker ? 0 : SharedStyle.Bubble.side)
                    .padding(.top, quoteTop)
                    .layoutValue(key: ChatBubbleSpans.self, value: .natural)
            }
            if timeIsInWords {
                ChatBubbleWords(tail: tail, lastLine: $container.lastLine) {
                    content
                    meta
                }
                .padding(contentPadding)
                .layoutValue(key: ChatBubbleSpans.self, value: .fitted)
            } else if isSticker {
                // at the row's own side under a wider quote, the reactions with it
                sticker
                    .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
                    .layoutValue(key: ChatBubbleSpans.self, value: .natural)
            } else {
                ChatBubbleColumn(spacing: SharedStyle.Space.x4) {
                    content
                }
                .padding(contentPadding)
            }
            if !timeIsInWords && !isSticker {
                foot
                    .layoutValue(key: ChatBubbleSpans.self, value: .natural)
            }
        }
        .background(isSticker ? Color.clear : ground)
        .clipShape(shape)
        .contentShape(shape)
        // one element for VoiceOver: the sender, the words, the time and the marks in the order drawn
        .accessibilityElement(children: .combine)
    }

    private var sticker: some View {
        ChatBubbleColumn {
            ChatBubbleColumn(spacing: SharedStyle.Space.x4) {
                content
            }
            .padding(contentPadding)
            .overlay(alignment: .bottomTrailing) {
                ChatBubbleMeta(message: message, isPinned: config.isPinned, readBy: config.readBy, tint: SharedStyle.Colors.Text.white)
                    .padding(SharedStyle.Label.badge)
                    .background(SharedStyle.Colors.Elements.activeFill.opacity(0.9), in: Capsule())
                    .padding(SharedStyle.Space.x6)
            }
            if !$container.reactionKinds.isEmpty {
                foot
                    .layoutValue(key: ChatBubbleSpans.self, value: .natural)
            }
        }
    }

    /// a hidden sender's row, folded as a withdrawn one is: the name, and "Hidden message"
    var folded: some View {
        ChatBubbleColumn {
            senderName(on: .bubble)
            standIn("eye.slash", String(localized: "Chat.hide.folded", defaultValue: "Hidden message"))
                .padding(.horizontal, SharedStyle.Bubble.side)
                .padding(.top, isNamed ? SharedStyle.Bubble.underName : SharedStyle.Bubble.top)
                .padding(.bottom, SharedStyle.Bubble.bottom)
        }
        .background(ground)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    var shape: ChatBubbleShape {
        ChatBubbleShape(isOwn: isOwn, joinsAbove: join.value.above, joinsBelow: join.value.below)
    }
}

private extension ChatMessageRow {
    @ViewBuilder
    func senderName(on ground: HatColor.Ground) -> some View {
        if isNamed {
            let name = isGroupChat ? authors.name(for: message, fallback: config.senderDisplayName) : config.senderDisplayName
            HatsBesideName(hats: senderHats, spoken: name, ground: ground) {
                Text(name)
                    .font(SharedStyle.Fonts.messageSender)
                    .foregroundStyle(authors.color(forNick: message.nick) ?? SharedStyle.Colors.Chat.inboundAttr.opacity(0.7))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, SharedStyle.Bubble.side)
            .padding(.top, SharedStyle.Bubble.top)
        }
    }

    /// the XEP-0317 hats the sender wears in the room now, as their presence says
    var senderHats: [TackyTypes.Hat] {
        isGroupChat ? authors.hats(for: message) : []
    }

    /// "Forwarded from <author>, <date>"; a bare `forward_from` named as a reply's author is
    var forwardLine: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: "arrowshape.turn.up.right")
                .accessibilityHidden(true)
            Text(forwardText)
                .lineLimit(2)
        }
        .font(SharedStyle.Fonts.messageMeta)
        .foregroundStyle(words)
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
        if let when = $container.forwardWhen {
            return String(localized: "Chat.message.forwardedFromWithDate", defaultValue: "Forwarded from \(author), \(when)")
        }
        return String(localized: "Chat.message.forwardedFrom", defaultValue: "Forwarded from \(author)")
    }

    /// the quote keeps its thumbnail's square either way, so the row stays the height it was measured at
    var quote: some View {
        ChatReplyPreview(
            author: replyAuthor,
            quotedBody: message.quotedWords,
            retracted: false,
            attachments: message.replyKind.isEmpty || message.replyKind == "spoiler" ? [] : replyTarget?.attachments ?? [],
            kind: message.replyKind,
            accentColor: quoteTint,
            textColor: words,
            action: message.replyID.isEmpty ? nil : onOpenReply
        )
    }

    /// ours on our bubble, else the quoted room-mate's colour, else the accent
    var quoteTint: Color {
        if isOwn { return SharedStyle.Colors.Chat.outboundQuote }
        if isGroupChat, let nick = RoomAddress.nick(ofOccupant: message.replyAuthorJID), let color = authors.color(forNick: nick) {
            return color
        }
        return SharedStyle.Colors.Elements.active
    }

    @ViewBuilder
    var content: some View {
        if message.retracted {
            standIn("trash", tombstone)
        } else if message.isTooLarge || message.unopenedWords != nil {
            standIn("exclamationmark.circle", message.body)
        } else if message.isWaitingForKey {
            standIn("key", message.body)
        } else if message.spoiler && !spoilerShown {
            ChatSpoilerCover(hint: message.spoilerHint, ink: words) { spoilerShown = true }
        } else if let invite = message.invite {
            ChatRoomInviteCard(invite: invite, isOwn: isOwn, onAccept: onAcceptInvite, onDecline: onDeclineInvite)
        } else if let callInvite = message.callInvite {
            ChatCallInviteCard(invite: callInvite, isOwn: isOwn, onJoin: onJoinCall, onDecline: onDeclineCall)
        } else if let location = message.location {
            ChatLocationCardView(
                location: location, updated: message.editedTimestamp > 0 ? dateFromMicroseconds(message.editedTimestamp) : message.date, isOwnBubble: isOwn
            )
        } else if let card = message.contactCard {
            ChatContactCardView(avatars: avatars, card: card, owner: owner, isOwnBubble: isOwn)
        } else {
            if !message.attachments.isEmpty {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    let media = message.attachments.filter(ChatMediaGroup.takes)
                    if !media.isEmpty {
                        ChatMediaGroup(attachments: media, message: message, owner: owner, chat: chat)
                    }
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                        if WebxdcRules.isApp(attachment, in: message) {
                            ChatWebxdcCardView(attachment: attachment, message: message, owner: owner, chat: chat)
                        } else if !ChatMediaGroup.takes(attachment) {
                            AttachmentBubbleView(attachment: attachment, message: message, owner: owner, chat: chat)
                        }
                    }
                }
            }
            // a sticker's words are its name, the picture's alt, not a body
            if !message.body.isEmpty && !isSticker {
                ChatMessageBodyText(
                    plain: shownWords?.plain ?? $container.bodyText, styled: shownWords.map(\.styled) ?? $container.styledBody, color: words,
                    rule: rule
                )
                .tint(rule)
                .environment(\.chatWordsVeiled, $container.isVeiled && shownWords == nil)
                .environment(\.openURL, OpenURLAction { url in
                    guard url == BodyLinks.veilURL else { return onOpenLink(url) }
                    shownWords = $container.unveiled
                    return .handled
                })
                .onChange(of: $container.bodyText) { shownWords = nil }
            } else if message.attachments.isEmpty && !message.isSealed {
                Text(fallbackText)
                    .font(SharedStyle.Fonts.messageText)
                    .foregroundStyle(SharedStyle.Colors.Chat.systemText)
                    .multilineTextAlignment(.leading)
            }
            ForEach(message.linkPreviews, id: \.url) { preview in
                ChatLinkCard(preview: preview, accent: rule, ink: words)
            }
        }
    }

    /// the words in the place of a message that is not shown: deleted, hidden, too large, not opened, its key still to come
    func standIn(_ systemImage: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x4) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.caption)
                .accessibilityHidden(true)
            Text(words)
                .font(SharedStyle.Fonts.subheadline)
        }
        .foregroundStyle(SharedStyle.Colors.Chat.systemText)
    }

    /// "Message deleted", or who moderated it and why (XEP-0425)
    var tombstone: String {
        let moderator = message.moderatedBy
        guard !moderator.isEmpty else { return message.retractedWords }
        let who = RoomAddress.nick(ofOccupant: moderator) ?? moderator
        let base = String(localized: "Rooms.message.moderated", defaultValue: "Deleted by moderator \(who)")
        return message.moderationReason.isEmpty ? base : "\(base): \(message.moderationReason)"
    }

    /// a row with neither words nor file: the backend's word for why, or nothing
    var fallbackText: String {
        if !message.error.isEmpty { return message.error }
        if message.failReason == "decrypt" { return String(localized: .chatsListLastMsgDecryptionFailed) }
        return "…"
    }

    var foot: some View {
        ChatBubbleFoot {
            reactions
            if !isSticker {
                meta
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, SharedStyle.Bubble.side)
        .padding(.bottom, SharedStyle.Bubble.bottom)
    }

    var meta: some View {
        ChatBubbleMeta(message: message, isPinned: config.isPinned, readBy: config.readBy, tint: words)
    }

    @ViewBuilder
    var reactions: some View {
        if !$container.reactionKinds.isEmpty {
            ChatReactions(kinds: $container.reactionKinds, canReact: canReact, tint: words, onReact: onReact, reactorName: reactorName)
        }
    }

    var quoteTop: CGFloat {
        if isSticker { return showsForward ? SharedStyle.Space.x4 : 0 }
        return showsForward || isNamed ? SharedStyle.Bubble.underName : SharedStyle.Bubble.side
    }

    var contentPadding: EdgeInsets {
        let hasHead = showsForward || showsQuote
        if isSticker { return EdgeInsets(top: hasHead ? SharedStyle.Space.x4 : 0, leading: 0, bottom: 0, trailing: 0) }
        let top = if !startsInWords {
            hasHead || isNamed ? SharedStyle.Bubble.cardUnderHead : SharedStyle.Bubble.cardTop
        } else {
            !showsQuote && (showsForward || isNamed) ? SharedStyle.Bubble.underName : SharedStyle.Bubble.top
        }
        let bottom = timeIsInWords ? SharedStyle.Bubble.bottom : SharedStyle.Bubble.gap
        return .init(top: top, leading: SharedStyle.Bubble.side, bottom: bottom, trailing: SharedStyle.Bubble.side)
    }
}

// MARK: - Values read off the row

extension ChatMessageRow {
    var message: TackyMessage { container.message }
    var config: ChatMessageContainerItem.Config { container.config }
    /// a logged call's side is its direction: libtacky's `is_outgoing` is false on every one
    var isOwn: Bool { message.call.map(\.outgoing) ?? message.isOutgoing }
    var isSelecting: Bool { config.selection != .off }
    /// a sticker (XEP-0449), drawn without a bubble
    var isSticker: Bool { $container.isSticker }
    var hasReply: Bool { !message.replyID.isEmpty || !message.replyBody.isEmpty || message.replyToTimestamp > 0 }
    var isNamed: Bool { config.showsSenderName && !isOwn }
    var showsForward: Bool { message.isForward && !message.retracted }
    var showsQuote: Bool { hasReply && !message.retracted }
    /// words in the place of a message that is not shown (`standIn`)
    var isStoodInFor: Bool {
        message.retracted || message.isTooLarge || message.unopenedWords != nil || message.isWaitingForKey
    }
    /// one thing that is not words, whatever the row has
    var isCard: Bool {
        !isStoodInFor && ((message.spoiler && !spoilerShown) || message.invite != nil || message.callInvite != nil
            || message.location != nil || message.contactCard != nil)
    }
    var startsInWords: Bool { isStoodInFor || (!isCard && message.attachments.isEmpty) }
    var endsInWords: Bool {
        guard !isStoodInFor else { return true }
        guard !isCard, !isSticker, message.linkPreviews.isEmpty else { return false }
        return !message.body.isEmpty || (message.attachments.isEmpty && !message.isSealed)
    }
    /// the time is at the end of the words, not at the bubble's foot
    var timeIsInWords: Bool { endsInWords && $container.reactionKinds.isEmpty }
    /// what the bubble's words end in
    var tail: ChatBubbleTail {
        if isStoodInFor { return .block }
        if message.body.isEmpty { return .words(AttributedString(fallbackText)) }
        guard MessageStyling.isOn(), let pieces = shownWords.map(\.styled) ?? $container.styledBody, let last = pieces.last else {
            return .words(shownWords?.plain ?? $container.bodyText)
        }
        guard case .text(let text) = last else { return .block }
        return .words(text)
    }
    /// the bubble's words' colour
    var words: Color { isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr }
    /// a link's, a styled quotation's rule: the accent, our own bubble's words' colour on it
    var rule: Color { isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active }
    var ground: Color { isOwn ? SharedStyle.Colors.Chat.outbound : SharedStyle.Colors.Chat.inbound }
}

// MARK: - Selection

/// Selection mode's circle at the row's far end; a row that cannot be picked keeps the room.
struct ChatSelectionCircle: View {
    let mark: ChatRowSelection

    @ScaledMetric(relativeTo: .body) private var side = SharedStyle.Space.x24

    var body: some View {
        switch mark {
        case .off:
            EmptyView()

        case .unavailable:
            Color.clear.frame(width: side, height: side)

        case .picked, .unpicked:
            Image(systemName: mark == .picked ? "checkmark.circle.fill" : "circle")
                .resizable()
                .foregroundStyle(mark == .picked ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
                .frame(width: side, height: side)
                .padding(.bottom, SharedStyle.Space.x6)
                .accessibilityHidden(true)
        }
    }
}

/// In selection mode a tap anywhere on a row picks or unpicks it, and nothing under it opens.
struct ChatSelectionTap: ViewModifier {
    let mark: ChatRowSelection
    let message: TackyMessage
    let action: () -> Void

    func body(content: Content) -> some View {
        content.overlay {
            if mark != .off {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if mark != .unavailable { action() }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(ChatMessagePreview.text(for: message))
                    .accessibilityAddTraits(mark == .picked ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("chat.selection.row")
            }
        }
    }
}
