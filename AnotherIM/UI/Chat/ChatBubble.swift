import SwiftUI
import UIKit

/// What a bubble reads off its row at a cost, worked out once when the cell is configured, never again at a
/// redraw (a reply swipe redraws its row at every frame): sticker or not, the reaction kinds, the words with
/// the mentions marked and in their styled pieces, the forward's date.
struct ChatBubbleModel: Equatable {
    /// Where a message's pictures stand: at the bubble's edge alone (its time over them) or over a caption, inside
    /// its margins under a name, a forward or a quote, or none.
    enum MediaPlace: Equatable {
        case none
        case alone
        case captioned
        case framed

        var isEdge: Bool { self == .alone || self == .captioned }
    }

    let container: ChatMessageContainerItem
    let isSticker: Bool
    let mediaPlace: MediaPlace
    let reactionKinds: [ChatReactionKind]
    let bodyText: AttributedString
    let styledBody: [StyledPiece]?
    let forwardWhen: String?

    var message: TackyMessage { container.message }
    var isOwn: Bool { message.call.map(\.outgoing) ?? message.isOutgoing }

    init(_ container: ChatMessageContainerItem) {
        self.container = container
        let message = container.message
        let words = message.isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
        // our own bubble is the accent in the dark: a mention on it in the words' colour
        let mentionTint = message.isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active
        isSticker = !message.retracted && message.attachments.contains(where: \.isSticker)
        mediaPlace = Self.mediaPlace(message, showsName: container.config.showsSenderName && !(message.call.map(\.outgoing) ?? message.isOutgoing))
        reactionKinds = message.retracted ? [] : ChatReactionKind.kinds(message.reactions)
        // a member's @nick written as words counts as a mention; an address on our own bubble is underlined
        let mentions = message.mentions + container.config.nickMentions
        let ink = StyledInk(marker: words.opacity(0.55), mention: mentionTint, underlinesLinks: message.isOutgoing)
        // a search hit's words are marked on its plain text, as the styled pieces carry no ranges
        let matches = container.config.searchMatches
        let plain = BodyLinks.plain(message.body, mentions: mentions, ink: ink)
        bodyText = matches.isEmpty ? plain : BodyLinks.marked(plain, body: message.body, ranges: matches)
        styledBody = matches.isEmpty ? MessageStyling.blocks(of: message).map { blocks in
            MessageStyling.pieces(
                blocks,
                mentions: MessageStyling.mentionWords(message.body, mentions: mentions),
                ink: ink,
                lead: message.raw["me"].boolValue ? "/me " : ""
            )
        } : nil
        forwardWhen = message.isForward && message.forwardDate > 0
            ? Date(timeIntervalSince1970: TimeInterval(message.forwardDate)).formatted(date: .abbreviated, time: .shortened)
            : nil
    }

    static func mediaPlace(_ message: TackyMessage, showsName: Bool) -> MediaPlace {
        let attachments = message.attachments
        guard !message.retracted, !attachments.isEmpty, message.invite == nil, message.callInvite == nil, message.location == nil,
              message.contactCard == nil, attachments.allSatisfy({ ($0.isImage || $0.isVideo) && !$0.isSticker })
        else { return .none }
        if showsName || message.isForward || ChatBubble.hasReply(message) { return .framed }
        return message.body.isEmpty && message.linkPreviews.isEmpty ? .alone : .captioned
    }

    static func == (lhs: ChatBubbleModel, rhs: ChatBubbleModel) -> Bool {
        lhs.container == rhs.container
    }
}

/// what a bubble draws of the room's authors, as plain values: a join or a leave that changes none of them redraws
/// no bubble, and only what it shows is read
struct ChatBubbleAuthor: Equatable {
    var name = ""
    var color: Color?
    var quoteColor: Color?

    @MainActor
    init(_ model: ChatBubbleModel, isGroupChat: Bool, authors: RoomAuthorsModel) {
        let message = model.message
        let config = model.container.config
        if config.showsSenderName && !model.isOwn {
            name = isGroupChat ? authors.name(for: message, fallback: config.senderDisplayName) : config.senderDisplayName
            color = authors.color(forNick: message.nick)
        }
        if isGroupChat, !model.isOwn, ChatBubble.hasReply(message), !message.retracted, let nick = RoomAddress.nick(ofOccupant: message.replyAuthorJID) {
            quoteColor = authors.color(forNick: nick)
        }
    }
}

/// A message's bubble: the sender's name in a group, the forward's line, the quote, the content (the words, the
/// files, a card), and the foot with the marks and the reactions. A sticker has no bubble: its marks on a pill
/// over its corner. Drawn in the list and, lifted, over the menu.
struct ChatBubble: View, @MainActor Equatable {
    let model: ChatBubbleModel
    let canReact: Bool
    let replyAuthor: String
    let replyTarget: TackyMessage?
    let context: ChatRowContext
    var author: ChatBubbleAuthor

    init(model: ChatBubbleModel, context: ChatRowContext) {
        self.model = model
        self.context = context
        canReact = context.canReact(model.message)
        replyAuthor = context.replyAuthor(model.message)
        replyTarget = Self.hasReply(model.message) && !model.message.replyKind.isEmpty ? context.replyTarget(model.message) : nil
        author = ChatBubbleAuthor(model, isGroupChat: context.isGroupChat, authors: context.authors)
    }

    static func == (lhs: ChatBubble, rhs: ChatBubble) -> Bool {
        lhs.model == rhs.model && lhs.canReact == rhs.canReact && lhs.replyAuthor == rhs.replyAuthor
            && lhs.replyTarget?.timestamp == rhs.replyTarget?.timestamp && lhs.author == rhs.author
    }

    private var message: TackyMessage { model.message }
    private var isOwn: Bool { model.isOwn }
    private var config: ChatMessageContainerItem.Config { model.container.config }
    private var shape: ChatBubbleShape {
        ChatBubbleShape(isOwn: isOwn, joinsAbove: config.joinsAbove, joinsBelow: config.joinsBelow)
    }

    var body: some View {
        ChatBubbleColumn {
            senderName
            if model.mediaPlace.isEdge {
                ChatMediaLead {
                    edgeMedia
                    if model.mediaPlace == .captioned {
                        inner
                    }
                }
            } else {
                inner
                    .overlay(alignment: .bottomTrailing) {
                        if model.isSticker {
                            meta(tint: SharedStyle.Colors.Text.white)
                                .padding(SharedStyle.Label.badge)
                                .background(SharedStyle.Colors.Elements.activeFill.opacity(0.9), in: Capsule())
                                .padding(SharedStyle.Space.x6)
                        }
                    }
            }
            if hasFoot {
                foot
                    .layoutValue(key: ChatBubbleSpans.self, value: true)
            }
        }
        .background(model.isSticker ? AnyShapeStyle(Color.clear) : ground)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    static func hasReply(_ message: TackyMessage) -> Bool {
        !message.replyID.isEmpty || !message.replyBody.isEmpty || message.replyToTimestamp > 0
    }
}

// MARK: - Parts

private extension ChatBubble {
    /// the forward's line, the quote and the content inside the bubble's margins
    var inner: some View {
        ChatBubbleColumn(spacing: SharedStyle.Space.x4) {
            if message.isForward && !message.retracted {
                forwardLine
            }
            if Self.hasReply(message) && !message.retracted {
                quote
                    .layoutValue(key: ChatBubbleSpans.self, value: true)
            }
            content
        }
        .padding(contentPadding)
    }

    /// pictures at the bubble's edge, 2 in; alone, the time on a capsule over their corner
    var edgeMedia: some View {
        ChatMediaGroup(
            attachments: message.attachments,
            message: message,
            owner: context.owner,
            chat: context.chat,
            corners: .edge(isOwn: isOwn, joinsAbove: config.joinsAbove, joinsBelow: config.joinsBelow, top: true, bottom: model.mediaPlace == .alone)
        )
        .overlay(alignment: .bottomTrailing) {
            if model.mediaPlace == .alone {
                meta(tint: .white)
                    .padding(SharedStyle.Label.badge)
                    .background(.black.opacity(SharedStyle.Dim.overMedia), in: Capsule())
                    .padding(SharedStyle.Space.x6)
            }
        }
        .padding(SharedStyle.Bubble.mediaInset)
    }

    /// the marks under the content; a sticker's and a lone picture's are over them, so theirs only for reactions
    var hasFoot: Bool {
        (!model.isSticker && model.mediaPlace != .alone) || !model.reactionKinds.isEmpty
    }

    @ViewBuilder
    var senderName: some View {
        if config.showsSenderName && !isOwn {
            Text(author.name)
                .font(SharedStyle.Fonts.messageSender)
                .foregroundStyle(author.color ?? SharedStyle.Colors.Chat.inboundAttr.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, SharedStyle.Bubble.side)
                .padding(.top, SharedStyle.Bubble.top)
        }
    }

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
            author = bare == context.owner.rawValue ? String(localized: .chatMessageYou) : (bare.split(separator: "@").first.map(String.init) ?? from)
        }
        if let when = model.forwardWhen {
            return String(localized: "Chat.message.forwardedFromWithDate", defaultValue: "Forwarded from \(author), \(when)")
        }
        return String(localized: "Chat.message.forwardedFrom", defaultValue: "Forwarded from \(author)")
    }

    /// the quote keeps its thumbnail's square either way, so the row stays the height it was measured at
    @ViewBuilder
    var quote: some View {
        let view = ChatQuote(
            author: replyAuthor,
            text: message.replyBody,
            attachments: replyTarget?.attachments ?? [],
            kind: message.replyKind,
            tint: quoteTint,
            textColor: words
        )
        if message.replyID.isEmpty {
            view
        } else {
            Button { context.onOpenReply(message) } label: { view }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Chat.message.reply.open", defaultValue: "Shows the message it answers"))
        }
    }

    /// ours on our bubble, else the quoted room-mate's colour, else the accent
    var quoteTint: Color {
        if isOwn { return SharedStyle.Colors.Chat.outboundQuote }
        return author.quoteColor ?? SharedStyle.Colors.Elements.active
    }

    @ViewBuilder
    var content: some View {
        if message.retracted {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x4) {
                Image(systemName: "trash")
                    .font(SharedStyle.Fonts.caption)
                    .accessibilityHidden(true)
                Text(tombstone)
                    .font(SharedStyle.Fonts.subheadline)
            }
            .foregroundStyle(SharedStyle.Colors.Chat.systemText)
        } else if let invite = message.invite {
            ChatRoomInviteCard(invite: invite, isOwn: isOwn, onAccept: { context.onAcceptInvite(message) }, onDecline: { context.onDeclineInvite(message) })
        } else if let callInvite = message.callInvite {
            ChatCallInviteCard(invite: callInvite, isOwn: isOwn, onJoin: { context.onJoinCall(message, $0) }, onDecline: { context.onDeclineCall(message) })
        } else if let location = message.location {
            ChatLocationCardView(location: location, updated: message.editedTimestamp > 0 ? dateFromMicroseconds(message.editedTimestamp) : message.date, isOwnBubble: isOwn)
        } else if let card = message.contactCard {
            ChatContactCardView(avatars: context.avatars, card: card, owner: context.owner, isOwnBubble: isOwn)
        } else {
            if model.mediaPlace == .framed {
                ChatMediaGroup(attachments: message.attachments, message: message, owner: context.owner, chat: context.chat, corners: .framed)
            } else if !model.mediaPlace.isEdge, !message.attachments.isEmpty {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                        ChatAttachment(attachment: attachment, message: message, owner: context.owner, chat: context.chat)
                    }
                }
            }
            // a sticker's words are its name, not a body
            if !message.body.isEmpty && !model.isSticker {
                ChatBodyText(plain: model.bodyText, styled: model.styledBody, color: words, rule: rule)
            } else if message.attachments.isEmpty {
                Text(fallbackText)
                    .font(SharedStyle.Fonts.messageText)
                    .foregroundStyle(SharedStyle.Colors.Chat.systemText)
            }
            ForEach(message.linkPreviews, id: \.url) { preview in
                ChatLinkCard(preview: preview, accent: rule, ink: words)
            }
        }
    }

    /// "Message deleted", or who moderated it and why
    var tombstone: String {
        let moderator = message.moderatedBy
        guard !moderator.isEmpty else { return String(localized: .chatMessageDeleted) }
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

    /// the marks at the bubble's trailing edge for ours, its leading edge for theirs, the reactions at the other
    var foot: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if isOwn {
                reactions
                Spacer(minLength: 0)
                if showsMetaInFoot { meta(tint: words) }
            } else {
                if showsMetaInFoot { meta(tint: words) }
                Spacer(minLength: 0)
                reactions
            }
        }
        .padding(.init(top: 0, leading: SharedStyle.Bubble.side, bottom: SharedStyle.Bubble.bottom, trailing: SharedStyle.Bubble.side))
    }

    var showsMetaInFoot: Bool {
        !model.isSticker && model.mediaPlace != .alone
    }

    @ViewBuilder
    var reactions: some View {
        if !model.reactionKinds.isEmpty {
            ChatReactions(
                kinds: model.reactionKinds,
                canReact: canReact,
                tint: words,
                onReact: { context.onReact($0, message) },
                reactorName: context.reactorName
            )
        }
    }

    func meta(tint: Color) -> some View {
        ChatBubbleMeta(message: message, isPinned: config.isPinned, readBy: config.readBy, tint: tint)
    }

    var words: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    var rule: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active
    }

    var ground: AnyShapeStyle {
        guard isOwn else { return AnyShapeStyle(SharedStyle.Colors.Chat.inbound) }
        return AnyShapeStyle(LinearGradient(
            colors: [SharedStyle.Colors.Chat.outboundStartGradient, SharedStyle.Colors.Chat.outboundEndGradient],
            startPoint: .top,
            endPoint: .bottom
        ))
    }

    var contentPadding: EdgeInsets {
        if model.isSticker { return EdgeInsets() }
        let top = model.mediaPlace == .captioned
            ? SharedStyle.Space.x4
            : (config.showsSenderName ? SharedStyle.Bubble.topUnderName : SharedStyle.Bubble.top)
        return .init(
            top: top,
            leading: SharedStyle.Bubble.side,
            bottom: SharedStyle.Bubble.gap,
            trailing: SharedStyle.Bubble.side
        )
    }
}

// MARK: - Shape and layout

/// The bubble: rounded 17, its corners on the author's side 6 where the author's bubble above or below joins it.
struct ChatBubbleShape: Shape {
    var isOwn = false
    var joinsAbove = false
    var joinsBelow = false

    func path(in rect: CGRect) -> Path {
        let round = SharedStyle.Radius.bubble
        let top = joinsAbove ? SharedStyle.Radius.bubbleJoined : round
        let bottom = joinsBelow ? SharedStyle.Radius.bubbleJoined : round
        let radii = isOwn
            ? RectangleCornerRadii(topLeading: round, bottomLeading: round, bottomTrailing: bottom, topTrailing: top)
            : RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: round, topTrailing: round)
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }
}

/// A bubble led by its pictures: as wide as they are with their inset, the caption under them wrapped to that width
/// (the guide's "a narrow picture with a wide caption" left room beside it).
struct ChatMediaLead: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        guard let media = subviews.first else { return .zero }
        let lead = media.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let rest = subviews.dropFirst().reduce(CGFloat.zero) { $0 + $1.sizeThatFits(ProposedViewSize(width: lead.width, height: nil)).height }
        return CGSize(width: lead.width, height: lead.height + rest)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        var top = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: size.height))
            top += size.height
        }
    }
}

/// A part laid across the bubble's whole width (the foot, the quote), adding only its own width to it.
struct ChatBubbleSpans: LayoutValueKey {
    static let defaultValue = false
}

/// The inside of a bubble, top to bottom: each part at the leading edge in its own width, the bubble as wide as
/// the widest; a spanning part counts its natural width, then spans the whole, so a short bubble is not widened
/// to the column's limit.
struct ChatBubbleColumn: Layout {
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let width = columnWidth(proposal, subviews)
        let inner = ProposedViewSize(width: width, height: nil)
        let height = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(inner).height }
        return CGSize(width: width, height: height + spacing * CGFloat(max(subviews.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        let inner = ProposedViewSize(width: bounds.width, height: nil)
        var top = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(inner)
            let width = subview[ChatBubbleSpans.self] ? bounds.width : min(size.width, bounds.width)
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: size.height))
            top += size.height + spacing
        }
    }

    private func columnWidth(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let limit = proposal.width
        var width = CGFloat.zero
        for subview in subviews {
            if subview[ChatBubbleSpans.self] {
                let natural = subview.sizeThatFits(.unspecified).width
                width = max(width, limit.map { min(natural, $0) } ?? natural)
            } else {
                width = max(width, subview.sizeThatFits(ProposedViewSize(width: limit, height: nil)).width)
            }
        }
        return width
    }
}

/// The bubble's column: at most the guide's share of the width the row leaves it (the list's width, not the
/// screen's: a resized window), at its own side.
struct ChatBubbleWidth: Layout {
    let isOwn: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else { return subview.sizeThatFits(proposal) }
        let widest = width * SharedStyle.Size.bubbleShare
        let size = subview.sizeThatFits(ProposedViewSize(width: widest, height: proposal.height))
        return CGSize(width: max(widest, size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        guard let subview = subviews.first else { return }
        let proposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        if isOwn {
            subview.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: proposal)
        } else {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: proposal)
        }
    }
}

extension View {
    func chatBubbleWidth(isOwn: Bool) -> some View {
        ChatBubbleWidth(isOwn: isOwn) { self }
    }
}
