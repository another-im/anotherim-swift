import AnotherComponents
import AnotherDesign
import AnotherModels
import ConversationCore
import SwiftUI

/// The widest a bubble may be in this transcript; the transcript measures it.
extension EnvironmentValues {
    @Entry var bubbleWidth: CGFloat = 320
}

/// One bubble's row, as Signal draws it (`CVComponent*`): ours on the right
/// in the gradient, theirs on the left; a run's joined corners smaller; a
/// room's name over the first and picture beside the last; reactions under
/// it; a failed send's line. The bubble is one VoiceOver element: who,
/// what, when, edited, how it went; `spokenActions` are its actions.
struct MessageRowView<SpokenActions: View>: View {
    let row: MessageRow
    let highlighted: Bool
    let selecting: Bool
    let selected: Bool
    /// The swipe to reply, on the bubble (iOS).
    var onReplyDrag: (CGFloat) -> Void = { _ in }
    var onReplyEnd: () -> Void = {}
    @ViewBuilder var spokenActions: () -> SpokenActions
    @Environment(ConversationModel.self) private var model
    @Environment(\.messageActions) private var actions
    @Environment(\.bubbleWidth) private var width

    private var message: MessageItem { row.message }
    private var mine: Bool { message.sender.isMe }

    var body: some View {
        HStack(alignment: .bottom, spacing: Space.small) {
            if selecting {
                SelectionMark(selected).frame(maxHeight: .infinity, alignment: .center)
            }
            if mine { Spacer(minLength: Space.large * 2) }
            if row.reservesAvatar {
                if row.showsAvatar {
                    AvatarView(Avatar(name: message.sender.name, jid: message.sender.jid, account: model.chat.account), size: AvatarSize.small)
                        .onTapGesture { if model.header.isRoom, !selecting { actions.openMember(message.sender.name) } }
                        .accessibilityHidden(true)
                } else {
                    Color.clear.frame(width: AvatarSize.small, height: 1)
                }
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                MessageBubble(row: row, highlighted: highlighted)
                    #if os(iOS)
                    .gesture(ReplyPan(onChange: onReplyDrag, onEnd: onReplyEnd))
                    #endif
                    .frame(maxWidth: width, alignment: mine ? .trailing : .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(spokenLabel)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityActions(spokenActions)
                if !message.reactions.isEmpty { ReactionsRow(message: message) }
                let actions = model.actions(of: message)
                if !actions.isEmpty {
                    // A bot's keyboard, a button a row as Telegram lays it out.
                    VStack(spacing: Space.tight) {
                        ForEach(actions, id: \.id) { action in
                            Button { Task { await model.press(action, on: message) } } label: {
                                Text(verbatim: action.label).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: width)
                    .accessibilityIdentifier("message.actions")
                }
                if message.delivery == .failed {
                    FailedLine(message: message)
                } else if !message.leftOut.isEmpty, message.kind != .retracted {
                    // Trusting one of their keys lets the next message reach them.
                    Label { Text("Not delivered to \(message.leftOut.joined(separator: ", "))", bundle: .module) } icon: { Image(systemName: "lock.slash") }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !mine { Spacer(minLength: Space.large * 2) }
        }
        .padding(.top, row.isFirst ? Space.small : 1)
        .padding(.horizontal, Bubble.gutter)
        .contentShape(.rect)
    }

    /// "You" or who, what it is, the time, edited, not encrypted, how it went.
    private var spokenLabel: Text {
        let who = mine ? String(localized: "You", bundle: .module) : (message.sender.name.isEmpty ? model.header.title : message.sender.name)
        var parts = [who, MessagePreview(message).text, TimeText().clock(message.date)]
        if message.edited { parts.append(String(localized: "edited", bundle: .module)) }
        if Footer.lock(message, chatEncrypted: model.header.encrypted) == "lock.open" { parts.append(String(localized: "not encrypted", bundle: .module)) }
        if mine, let delivery = message.delivery {
            let state: String = switch delivery {
            case .sending: String(localized: "Sending", bundle: .module)
            case .sent: String(localized: "Sent", bundle: .module)
            case .delivered: String(localized: "Delivered", bundle: .module)
            case .read: String(localized: "Read", bundle: .module)
            case .failed: String(localized: "Not sent", bundle: .module)
            }
            parts.append(state)
        }
        return Text(verbatim: parts.filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The bubble: what it quotes, its content, its footer. The footer ends
/// the words' last line when it fits there (a clear copy of it closes the
/// text and keeps its place), else it takes a line of its own; a picture
/// or an album goes edge to edge, the footer over it when no words go with it.
struct MessageBubble: View {
    let row: MessageRow
    let highlighted: Bool
    @Environment(ConversationModel.self) private var model
    @Environment(\.messageActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.bubbleWidth) private var width

    private var message: MessageItem { row.message }
    private var mine: Bool { message.sender.isMe }
    private var ink: Color { mine ? .bubbleOutgoingText : .bubbleIncomingText }
    private var seen: Bool { model.lastReadByPeer == message.key && model.header.isRoom }

    /// A sticker goes without the bubble, and a round video note.
    private var bare: Bool {
        if case .sticker = message.kind { return true }
        return isVideoNote
    }

    /// A video message alone (Telegram's round one): a circle, no bubble.
    private var isVideoNote: Bool {
        message.attachments.count == 1 && message.attachments[0].kind == .videoNote && message.body.isEmpty
    }

    /// Pictures and videos only (a caption allowed): edge to edge.
    private var edgeToEdge: Bool {
        guard case .media = message.kind, message.links.isEmpty, !message.attachments.isEmpty, !isVideoNote else { return false }
        return message.attachments.allSatisfy { AttachmentsView.visualKinds.contains($0.kind) }
    }

    /// The words are the bubble's last line and run the way the screen
    /// does (a right-to-left line in a left-to-right screen ends on the
    /// other side from the footer).
    private var footerInline: Bool {
        let words: Bool = switch message.kind {
        case .text: true
        case .media: !message.body.isEmpty
        default: false
        }
        guard words, message.links.isEmpty, BodyText.endsInLine(message) else { return false }
        return BodyText.isRightToLeft(message.body) == (layoutDirection == .rightToLeft)
    }

    private var hasHeader: Bool { row.showsName || message.forward != nil || message.reply != nil }

    var body: some View {
        Group {
            if edgeToEdge { mediaBody } else { padded }
        }
        .overlay {
            if highlighted { shape.fill(.accent.opacity(0.25)).allowsHitTesting(false) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: highlighted)
        #if os(iOS)
        .contentShape(.contextMenuPreview, shape)
        #endif
    }

    private var padded: some View {
        let inline = footerInline
        return withFooter(inline: inline) {
            header
            MessageContent(message: message, ink: ink, trailer: inline ? Footer.space(message, seen: seen, chatEncrypted: model.header.encrypted) : nil)
            if let link = message.links.first {
                LinkPreviewCard(url: link.url, title: link.title, summary: link.summary, site: link.site, image: link.image.flatMap(Platform.image))
            }
        }
        .padding(bare ? EdgeInsets() : Bubble.padding)
        .background {
            if !bare { shape.fill(fill) }
        }
    }

    /// The pictures flush with the bubble's sides (and its top, with nothing
    /// above them), the caption under them; without one the footer sits on
    /// the picture.
    private var mediaBody: some View {
        let inline = footerInline
        return VStack(alignment: .leading, spacing: 0) {
            if hasHeader {
                BubbleStack(spacing: Space.tight, trailingLast: false) { header }
                    .padding(.horizontal, Bubble.padding.leading)
                    .padding(.top, Bubble.padding.top)
                    .padding(.bottom, Space.small)
            }
            AttachmentsView(message: message, ink: ink, flush: true)
            if !message.body.isEmpty {
                withFooter(inline: inline) {
                    BodyText(message: message, ink: ink, trailer: inline ? Footer.space(message, seen: seen, chatEncrypted: model.header.encrypted) : nil)
                }
                .padding(Bubble.padding)
            }
        }
        .frame(width: AttachmentsView.mediaWidth(width, flush: true), alignment: .leading)
        .background(fill)
        .clipShape(shape)
        .overlay(alignment: .bottomTrailing) {
            if message.body.isEmpty {
                Footer(message: message, ink: .white, seen: seen, onMedia: true).padding(Space.small)
            }
        }
    }

    /// The pieces one under another, the footer last on a line of its own
    /// or over the end of the words' last line.
    private func withFooter(inline: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        BubbleStack(spacing: Space.tight, trailingLast: !inline) {
            content()
            if !inline { Footer(message: message, ink: ink, seen: seen) }
        }
        .overlay(alignment: .bottomTrailing) {
            if inline { Footer(message: message, ink: ink, seen: seen) }
        }
    }

    /// The name of a room's author, a forward, a quote.
    @ViewBuilder private var header: some View {
        if row.showsName {
            Text(verbatim: message.sender.name)
                .font(.senderName)
                .foregroundStyle(Avatar(name: message.sender.name, jid: message.sender.jid).tone.ink)
                .onTapGesture { if model.header.isRoom, model.selection == nil { actions.openMember(message.sender.name) } }
        }
        if let forward = message.forward {
            Label { Text("Forwarded from \(forward.author)", bundle: .module) } icon: { Image(systemName: "arrowshape.turn.up.right") }
                .font(.messageMeta)
                .foregroundStyle(ink.opacity(0.7))
        }
        if let reply = message.reply {
            Button { Task { await model.window.jump(to: .reply(of: message)) } } label: {
                QuoteView(
                    author: reply.author,
                    tint: mine ? ink : Avatar(name: reply.author, jid: reply.authorJID).tone.ink,
                    snippet: Snippet(reply.preview.text, symbol: reply.preview.symbol)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("message.quote")
        }
    }

    private var fill: AnyShapeStyle {
        mine ? AnyShapeStyle(.bubbleOutgoing) : AnyShapeStyle(.bubbleIncoming)
    }

    /// Round, with the corners a run joins smaller (Signal's).
    private var shape: UnevenRoundedRectangle {
        let big = Bubble.radius
        let small = Bubble.joinedRadius
        return mine
            ? UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: big, bottomTrailingRadius: row.isLast ? big : small, topTrailingRadius: row.isFirst ? big : small)
            : UnevenRoundedRectangle(topLeadingRadius: row.isFirst ? big : small, bottomLeadingRadius: row.isLast ? big : small, bottomTrailingRadius: big, topTrailingRadius: big)
    }
}

/// A bubble's insides, one under another, as wide as the widest of them
/// (not as wide as offered), the last one (the footer on a line of its own)
/// at the right unless `trailingLast` is off.
struct BubbleStack: Layout {
    var spacing: CGFloat
    var trailingLast = true

    /// The widest child's own width (a line of text unwrapped, a quote
    /// without its spacer), no wider than offered.
    private func width(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let limit = proposal.width ?? .infinity
        return subviews.map { min($0.sizeThatFits(.unspecified).width, limit) }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = width(proposal, subviews)
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            let last = trailingLast && index == subviews.count - 1
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let width = last ? min(size.width, bounds.width) : bounds.width
            subview.place(at: CGPoint(x: last ? bounds.maxX - width : bounds.minX, y: y), proposal: ProposedViewSize(width: width, height: size.height))
            y += size.height + spacing
        }
    }
}

/// What the message is: words, pictures, a file, a voice note, a sticker,
/// a place, an invitation, a deleted message.
struct MessageContent: View {
    let message: MessageItem
    let ink: Color
    /// The footer's clear copy, closing the words.
    var trailer: Text?
    @ScaledMetric(relativeTo: .largeTitle) private var stickerSize: CGFloat = 64

    var body: some View {
        switch message.kind {
        case .text:
            BodyText(message: message, ink: ink, trailer: trailer)

        case .media:
            VStack(alignment: .leading, spacing: Space.tight) {
                AttachmentsView(message: message, ink: ink)
                if !message.body.isEmpty { BodyText(message: message, ink: ink, trailer: trailer) }
            }

        case .sticker(let emoji):
            Text(verbatim: emoji ?? "🙂").font(.system(size: stickerSize))

        case .location(let place):
            PlaceCard(place: place, ink: ink)

        case .contact(let card):
            ContactCardView(card: card, ink: ink)

        case .poll(let poll):
            // Redrawn at its deadline, when it turns to the final results.
            TimelineView(.explicit(poll.deadline.map { [$0] } ?? [])) { context in
                PollCard(poll: poll, mine: message.sender.isMe, now: context.date, ink: ink)
            }

        case .invitation(let room, let video):
            InvitationCard(message: message, room: room, video: video, ink: ink)

        case .retracted:
            Text("Message deleted", bundle: .module)
                .italic()
                .foregroundStyle(ink.opacity(0.6))

        case .notice, .call, .unreadable:
            Text(verbatim: message.body).foregroundStyle(ink)
        }
    }
}

/// Time, "edited", an open lock on a message that went or came in the
/// clear (encryption is the rule, so an encrypted one goes without), a
/// warning on one from a device not trusted, our ticks, and the eye on the
/// last message a room's members have read. Over a picture: white on dark
/// glass.
struct Footer: View {
    let message: MessageItem
    let ink: Color
    let seen: Bool
    var onMedia = false
    @Environment(ConversationModel.self) private var model

    var body: some View {
        HStack(spacing: 3) {
            if message.edited { Text("edited", bundle: .module) }
            if let symbol = Self.lock(message, chatEncrypted: model.header.encrypted) { Image(systemName: symbol).imageScale(.small) }
            Text(verbatim: TimeText().clock(message.date))
            if seen { Image(systemName: "eye").imageScale(.small) }
            if let delivery = message.delivery, message.sender.isMe { DeliveryTicks(delivery) }
        }
        .font(.messageMeta)
        .foregroundStyle(onMedia ? AnyShapeStyle(.white) : AnyShapeStyle(ink.opacity(0.65)))
        .padding(.horizontal, onMedia ? 6 : 0)
        .padding(.vertical, onMedia ? 2 : 0)
        .background(onMedia ? AnyShapeStyle(.black.opacity(0.45)) : AnyShapeStyle(.clear), in: .capsule)
    }

    /// The lock a message shows: none when encrypted, as it should be; an
    /// open one only where it stands out -- a message in the clear in a chat
    /// that is encrypted. A chat in the clear says so once, in its banner
    /// and composer, not on every message.
    static func lock(_ message: MessageItem, chatEncrypted: Bool) -> String? {
        if case .retracted = message.kind { return nil }
        switch message.encryption {
        case .none: return chatEncrypted ? "lock.open" : nil
        case .omemo: return message.untrustedSender ? "lock.trianglebadge.exclamationmark" : nil
        case .unreadable: return nil
        }
    }

    /// The footer in clear text, as wide as the footer or a little wider:
    /// put at the end of the words, it keeps the footer's place on their
    /// last line, or wraps to a line of its own when the line is full.
    static func space(_ message: MessageItem, seen: Bool, chatEncrypted: Bool) -> Text {
        let gap = Text(verbatim: " ")
        var pieces = [gap, gap]
        if message.edited { pieces += [Text("edited", bundle: .module), gap] }
        if let symbol = lock(message, chatEncrypted: chatEncrypted) { pieces += [Text(Image(systemName: symbol)), gap] }
        pieces.append(Text(verbatim: TimeText().clock(message.date)))
        if seen { pieces += [gap, Text(Image(systemName: "eye"))] }
        if message.sender.isMe, let delivery = message.delivery {
            pieces += [gap, Text(Image(systemName: "checkmark.circle"))]
            // Two ticks, or the spinner of one being sent, which is wider than one.
            if delivery != .sent, delivery != .failed { pieces.append(Text(Image(systemName: "checkmark.circle"))) }
        }
        return pieces.reduce(Text(verbatim: ""), +).font(.messageMeta).foregroundStyle(Color.clear)
    }
}

/// The chips under a bubble: each emoji and how many; ours stand out. A tap
/// on one adds ours or takes it back; holding it (its menu, VoiceOver's
/// action) says who.
struct ReactionsRow: View {
    let message: MessageItem
    @Environment(ConversationModel.self) private var model
    @State private var who: Reaction?

    var body: some View {
        HStack(spacing: Space.tight) {
            ForEach(message.reactions, id: \.emoji) { reaction in
                Button { Task { await model.react(reaction.emoji, to: message) } } label: {
                    HStack(spacing: 2) {
                        Text(verbatim: reaction.emoji)
                        if reaction.reactors.count > 1 { Text(verbatim: "\(reaction.reactors.count)").font(.caption.monospacedDigit()) }
                    }
                    .padding(.horizontal, Space.small)
                    .padding(.vertical, 3)
                    .background(reaction.mine ? AnyShapeStyle(.accent.opacity(0.25)) : AnyShapeStyle(.bar), in: .capsule)
                    .overlay(Capsule().strokeBorder(reaction.mine ? Color.accent : .clear, lineWidth: 1))
                    // The chip stays small; the finger gets more.
                    .padding(.vertical, Space.tight)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { who = reaction } label: { Label { Text("Who Reacted", bundle: .module) } icon: { Image(systemName: "person.2") } }
                }
                .accessibilityAction(named: Text("Who Reacted", bundle: .module)) { who = reaction }
                .popover(item: Binding(get: { who?.emoji == reaction.emoji ? who : nil }, set: { who = $0 })) { reaction in
                    VStack(alignment: .leading, spacing: Space.tight) {
                        Text(verbatim: reaction.emoji).font(.largeTitle)
                        ForEach(reaction.reactors, id: \.self) { Text(verbatim: $0) }
                    }
                    .padding()
                    .presentationCompactAdaptation(.popover)
                }
                .accessibilityLabel(reaction.mine
                    ? Text("\(reaction.emoji) \(reaction.reactors.count), including you", bundle: .module)
                    : Text(verbatim: "\(reaction.emoji) \(reaction.reactors.count)"))
            }
        }
    }
}

extension Reaction: @retroactive Identifiable {
    public var id: String { emoji }
}

/// "Not sent", why, and Retry.
struct FailedLine: View {
    let message: MessageItem
    @Environment(ConversationModel.self) private var model

    var body: some View {
        Button { Task { await model.resend(message) } } label: {
            Label {
                Text(verbatim: [String(localized: "Not sent", bundle: .module), message.failReason, String(localized: "Retry", bundle: .module)].compactMap(\.self).joined(separator: " · "))
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .font(.caption)
            .foregroundStyle(.negative)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("message.retry")
    }
}

/// An invitation to a room or a group call, with its answers.
struct InvitationCard: View {
    let message: MessageItem
    let room: String
    let video: Bool?
    let ink: Color
    @Environment(ConversationModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Label {
                if let video {
                    Text(video ? "Video group call" : "Group call", bundle: .module).font(.headline)
                } else {
                    Text("Invitation to a group", bundle: .module).font(.headline)
                }
            } icon: {
                Image(systemName: video == nil ? "person.3" : (video == true ? "video" : "phone"))
            }
            Text(verbatim: room).font(.footnote).foregroundStyle(ink.opacity(0.7))
            if !message.sender.isMe {
                HStack {
                    Button { Task { await model.accept(message) } } label: { Text(video == nil ? "Join" : "Join call", bundle: .module) }
                        .prominentButton()
                    Button { Task { await model.decline(message) } } label: { Text("Decline", bundle: .module) }
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
        }
        .foregroundStyle(ink)
    }
}

/// A shared place: its name and address when given, the coordinates and
/// how near, and Open in Maps. No map is drawn: fetching one would tell
/// the map's server which place was shared (as anotherim-js's card).
struct PlaceCard: View {
    let place: Place
    let ink: Color
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Label {
                Text(verbatim: place.name.isEmpty ? String(localized: "Location", bundle: .module) : place.name).font(.headline)
            } icon: {
                Image(systemName: "mappin.and.ellipse")
            }
            if !place.address.isEmpty {
                Text(verbatim: place.address).font(.footnote)
            }
            Text(verbatim: coordinates).font(.footnote.monospacedDigit()).foregroundStyle(ink.opacity(0.7))
            Button { if let maps { openURL(maps) } } label: {
                Label { Text("Open in Maps", bundle: .module) } icon: { Image(systemName: "map") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("message.place.open")
        }
        .foregroundStyle(ink)
    }

    private var coordinates: String {
        let point = String(format: "%.5f, %.5f", place.latitude, place.longitude)
        guard let accuracy = place.accuracy, accuracy > 0 else { return point }
        return "\(point) · ±\(Int(accuracy.rounded())) m"
    }

    private var maps: URL? {
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [URLQueryItem(name: "ll", value: "\(place.latitude),\(place.longitude)")]
        if !place.title.isEmpty { parts?.queryItems?.append(URLQueryItem(name: "q", value: place.title)) }
        return parts?.url
    }
}

/// A poll as anotherim-js draws it: before we vote, a tap on an option
/// votes (ticks, then Vote, where it takes several); after, or once over,
/// each option's share, ours ticked, unless the creator hid the counts
/// until we vote. Retract Vote takes ours back; the creator has Close Poll.
struct PollCard: View {
    let poll: Poll
    let mine: Bool
    let now: Date
    let ink: Color
    @Environment(ConversationModel.self) private var model
    @State private var picked: Set<Int> = []

    var body: some View {
        let over = poll.isOver(at: now)
        let results = poll.showsResults(at: now)
        let ready = !poll.id.isEmpty && model.header.lock == nil
        VStack(alignment: .leading, spacing: Space.small) {
            Label {
                Text(verbatim: poll.question).font(.headline)
            } icon: {
                Image(systemName: "chart.bar")
            }
            if !poll.description.isEmpty {
                Text(verbatim: poll.description).font(.footnote)
            }
            ForEach(Array(poll.options.enumerated()), id: \.offset) { index, option in
                if results {
                    share(option, chosen: poll.mine.contains(index), hidden: poll.hideResults && poll.mine.isEmpty && !over)
                } else {
                    Button { pick(index) } label: {
                        HStack {
                            if poll.allowMultiple {
                                Image(systemName: picked.contains(index) ? "checkmark.square.fill" : "square")
                            }
                            Text(verbatim: "\(option.emoji) \(option.label)")
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!ready)
                    .accessibilityAddTraits(picked.contains(index) ? .isSelected : [])
                }
            }
            footer(over: over, ready: ready)
        }
        .foregroundStyle(ink)
        .accessibilityIdentifier("message.poll")
    }

    private func share(_ option: Poll.Option, chosen: Bool, hidden: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if chosen { Image(systemName: "checkmark.circle.fill") }
                Text(verbatim: "\(option.emoji) \(option.label)")
                Spacer(minLength: Space.small)
                if !hidden { Text(verbatim: "\(option.count)").monospacedDigit() }
            }
            if !hidden {
                ProgressView(value: Double(option.count), total: Double(max(poll.total, 1)))
                    .tint(ink)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func footer(over: Bool, ready: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Group {
                if poll.closes {
                    Text("Final results", bundle: .module)
                    if poll.unverified { Text("Not checked against its poll", bundle: .module) }
                } else if over {
                    Text("Final results · \(poll.total) votes", bundle: .module)
                } else if poll.id.isEmpty {
                    Text("Waiting for the group to confirm it", bundle: .module)
                } else if let deadline = poll.deadline {
                    Text("\(poll.total) votes · ends \(deadline, style: .time)", bundle: .module)
                } else {
                    Text("\(poll.total) votes", bundle: .module)
                }
            }
            .font(.footnote)
            .foregroundStyle(ink.opacity(0.7))
            HStack {
                if !poll.showsResults(at: now), poll.allowMultiple {
                    Button { Task { await model.vote(picked.sorted(), in: poll) } } label: { Text("Vote", bundle: .module) }
                        .prominentButton()
                        .disabled(!ready || picked.isEmpty)
                }
                if !poll.mine.isEmpty, !over {
                    Button { Task { await model.vote([], in: poll) } } label: { Text("Retract Vote", bundle: .module) }
                        .buttonStyle(.bordered)
                }
                if mine, !over {
                    Button { Task { await model.close(poll) } } label: { Text("Close Poll", bundle: .module) }
                        .buttonStyle(.bordered)
                }
            }
            .controlSize(.small)
        }
    }

    private func pick(_ index: Int) {
        guard poll.allowMultiple else {
            Task { await model.vote([index], in: poll) }
            return
        }
        if picked.contains(index) { picked.remove(index) } else { picked.insert(index) }
    }
}

/// A shared contact: the name its sender gave, the JID, the phones (a tap
/// copies one), Message and Add Contact. Nothing is added without the
/// reader's tap: the name is only the sender's word.
struct ContactCardView: View {
    let card: ContactCard
    let ink: Color
    @Environment(ConversationModel.self) private var model
    @Environment(\.messageActions) private var actions

    var body: some View {
        let own = !card.jid.isEmpty && card.jid.caseInsensitiveCompare(model.chat.account) == .orderedSame
        let address = card.jid.isEmpty ? (card.phones.first ?? "") : card.jid
        VStack(alignment: .leading, spacing: Space.small) {
            Label {
                Text(verbatim: card.title.isEmpty ? String(localized: "Contact", bundle: .module) : card.title).font(.headline)
            } icon: {
                Image(systemName: "person.crop.circle")
            }
            if !card.jid.isEmpty, card.jid != card.title {
                Text(verbatim: card.jid).font(.footnote).foregroundStyle(ink.opacity(0.7))
            }
            ForEach(card.phones, id: \.self) { phone in
                Button { Platform.copy(phone) } label: { Text(verbatim: phone).font(.footnote) }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Copies the number", bundle: .module))
            }
            if !own, !address.isEmpty {
                HStack {
                    if !card.jid.isEmpty {
                        Button { actions.messagePrivately(card.jid) } label: { Text("Message", bundle: .module) }
                            .prominentButton()
                            .accessibilityIdentifier("message.contact.message")
                    }
                    Button { actions.addContact(address, card.name) } label: { Text("Add Contact", bundle: .module) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("message.contact.add")
                }
                .controlSize(.small)
            }
        }
        .foregroundStyle(ink)
    }
}

/// A row in the middle of the transcript: a call, a notice, messages this
/// device could not read (tap for why). Plain words under a small symbol's
/// lead, not a capsule: the capsule is the day's.
struct EventRowView: View {
    let message: MessageItem
    let onCall: (Bool) -> Void
    @Environment(ConversationModel.self) private var model
    @State private var explaining = false

    var body: some View {
        Group {
            switch message.kind {
            case .call(let log):
                let line = Label {
                    Text(verbatim: [log.title, log.durationText, TimeText().clock(message.date)].compactMap(\.self).joined(separator: " · "))
                } icon: {
                    Image(systemName: log.symbol)
                }
                .foregroundStyle(log.isAlarming ? AnyShapeStyle(.negative) : AnyShapeStyle(.systemMessageText))
                // A 1:1 one calls back when it may; a room's joins its call going on; else it only says.
                if model.canCall {
                    Button { onCall(log.video) } label: { line }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Calls back", bundle: .module))
                } else if model.header.roomCall != nil, model.canGroupCall {
                    Button { Task { await model.groupCall(video: log.video) } } label: { line }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Joins the call", bundle: .module))
                } else {
                    line
                }

            case .unreadable(let count):
                Button { explaining = true } label: {
                    Label {
                        count == 1 ? Text("A message could not be decrypted", bundle: .module) : Text("\(count) messages could not be decrypted", bundle: .module)
                    } icon: {
                        Image(systemName: "lock.slash")
                    }
                    .foregroundStyle(.systemMessageText)
                }
                .buttonStyle(.plain)
                .alert(Text("Not decrypted", bundle: .module), isPresented: $explaining) {
                    Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
                } message: {
                    Text("They were encrypted before this device was trusted, or for the sender's other devices only. Ask the sender to verify this device and send them again.", bundle: .module)
                }

            default:
                Label { Text(verbatim: message.body) } icon: { Image(systemName: "info.circle") }
                    .foregroundStyle(.systemMessageText)
            }
        }
        .font(.systemPill)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Space.large)
        .padding(.vertical, Space.tight)
    }
}

/// Notices one after another, folded: "N events" and a chevron that opens
/// them in place (Signal's "3 updates in the group").
struct NoticesRow: View {
    let notices: [MessageItem]
    let onCall: (Bool) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: Space.tight) {
                    Text("\(notices.count) events", bundle: .module)
                    Image(systemName: "chevron.down")
                        .imageScale(.small)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.systemPill)
                .foregroundStyle(.systemMessageText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(expanded ? "Hides them" : "Shows them", bundle: .module))
            .accessibilityIdentifier("transcript.events")
            if expanded {
                ForEach(notices) { EventRowView(message: $0, onCall: onCall) }
            }
        }
    }
}

/// The day's header.
struct DayHeader: View {
    let date: Date

    var body: some View {
        Pill { Text(verbatim: TimeText().dayLabel(date)).font(.systemPill.weight(.semibold)).foregroundStyle(.systemMessageText) }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.small)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "New messages", where the unread begin.
struct UnreadDivider: View {
    var body: some View {
        HStack(spacing: Space.small) {
            Rectangle().fill(.separator).frame(height: 1)
            Text("New messages", bundle: .module).font(.systemPill.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
            Rectangle().fill(.separator).frame(height: 1)
        }
        .padding(.horizontal, Bubble.gutter)
        .padding(.vertical, Space.small)
        .accessibilityAddTraits(.isHeader)
    }
}

/// "… is typing", as the last row.
struct TypingRow: View {
    let names: [String]

    var body: some View {
        HStack(spacing: Space.small) {
            TypingDots()
                .padding(.horizontal, Space.medium)
                .padding(.vertical, Space.small)
                .background(.bubbleIncoming, in: .capsule)
            if names.contains(where: { !$0.isEmpty }) {
                Text(verbatim: names.filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, Bubble.gutter)
        .padding(.top, Space.small)
        .accessibilityLabel(Text("typing", bundle: .module))
    }
}
