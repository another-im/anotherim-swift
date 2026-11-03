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
                if message.delivery == .failed { FailedLine(message: message) }
            }
            if !mine { Spacer(minLength: Space.large * 2) }
        }
        .padding(.top, row.isFirst ? Space.small : 1)
        .padding(.horizontal, Bubble.gutter)
        .contentShape(.rect)
    }

    /// "You" or who, what it is, the time, edited, how it went.
    private var spokenLabel: Text {
        let who = mine ? String(localized: "You", bundle: .module) : (message.sender.name.isEmpty ? model.header.title : message.sender.name)
        var parts = [who, MessagePreview(message).text, TimeText().clock(message.date)]
        if message.edited { parts.append(String(localized: "edited", bundle: .module)) }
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

/// The bubble: what it quotes, its content, its footer.
struct MessageBubble: View {
    let row: MessageRow
    let highlighted: Bool
    @Environment(ConversationModel.self) private var model
    @Environment(\.messageActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var message: MessageItem { row.message }
    private var mine: Bool { message.sender.isMe }
    private var ink: Color { mine ? .bubbleOutgoingText : .bubbleIncomingText }

    /// A sticker or a lone picture goes without the bubble's padding.
    private var bare: Bool {
        if case .sticker = message.kind { return true }
        return false
    }

    var body: some View {
        BubbleStack(spacing: Space.tight) {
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
            MessageContent(message: message, ink: ink)
            if let link = message.links.first {
                LinkPreviewCard(url: link.url, title: link.title, summary: link.summary, site: link.site, image: link.image.flatMap(Platform.image))
            }
            Footer(message: message, ink: ink, seen: model.lastReadByPeer == message.key && model.header.isRoom)
        }
        .padding(bare ? EdgeInsets() : Bubble.padding)
        .background {
            if !bare {
                shape.fill(mine ? AnyShapeStyle(.bubbleOutgoing) : AnyShapeStyle(.bubbleIncoming))
            }
        }
        .overlay {
            if highlighted { shape.fill(.accent.opacity(0.25)).allowsHitTesting(false) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: highlighted)
        #if os(iOS)
        .contentShape(.contextMenuPreview, shape)
        #endif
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
/// (not as wide as offered), the last one (the footer) at the right.
struct BubbleStack: Layout {
    var spacing: CGFloat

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
            let last = index == subviews.count - 1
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
    @ScaledMetric(relativeTo: .largeTitle) private var stickerSize: CGFloat = 64

    var body: some View {
        switch message.kind {
        case .text:
            BodyText(message: message, ink: ink)

        case .media:
            VStack(alignment: .leading, spacing: Space.tight) {
                AttachmentsView(message: message, ink: ink)
                if !message.body.isEmpty { BodyText(message: message, ink: ink) }
            }

        case .sticker(let emoji):
            Text(verbatim: emoji ?? "🙂").font(.system(size: stickerSize))

        case .location(let place):
            Label(place.isEmpty ? String(localized: "Location", bundle: .module) : place, systemImage: "mappin.and.ellipse")
                .foregroundStyle(ink)

        case .contact(let name):
            Label(name.isEmpty ? String(localized: "Contact", bundle: .module) : name, systemImage: "person.crop.circle")
                .foregroundStyle(ink)

        case .poll(let question):
            Label(question.isEmpty ? String(localized: "Poll", bundle: .module) : question, systemImage: "chart.bar")
                .foregroundStyle(ink)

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

/// Time, "edited", the lock of an encrypted message, our ticks, and the eye
/// on the last message a room's members have read.
struct Footer: View {
    let message: MessageItem
    let ink: Color
    let seen: Bool

    var body: some View {
        HStack(spacing: 3) {
            if message.edited { Text("edited", bundle: .module) }
            if message.encryption == .omemo {
                Image(systemName: message.untrustedSender ? "lock.trianglebadge.exclamationmark" : "lock.fill")
                    .imageScale(.small)
            }
            Text(verbatim: TimeText().clock(message.date))
            if seen { Image(systemName: "eye").imageScale(.small) }
            if let delivery = message.delivery, message.sender.isMe { DeliveryTicks(delivery) }
        }
        .font(.messageMeta)
        .foregroundStyle(ink.opacity(0.65))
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

/// A row in the middle of the transcript: a call, a notice, messages this
/// device could not read (tap for why).
struct EventRowView: View {
    let message: MessageItem
    let onCall: (Bool) -> Void
    @Environment(ConversationModel.self) private var model
    @State private var explaining = false

    var body: some View {
        Group {
            switch message.kind {
            case .call(let log):
                let pill = Pill {
                    Label {
                        Text(verbatim: [log.title, log.durationText, TimeText().clock(message.date)].compactMap(\.self).joined(separator: " · "))
                    } icon: {
                        Image(systemName: log.symbol)
                    }
                    .foregroundStyle(log.isAlarming ? AnyShapeStyle(.negative) : AnyShapeStyle(.systemMessageText))
                }
                // A 1:1 one calls back when it may; a room's joins its call going on; else it only says.
                if model.canCall {
                    Button { onCall(log.video) } label: { pill }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Calls back", bundle: .module))
                } else if model.header.roomCall != nil, model.canGroupCall {
                    Button { Task { await model.groupCall(video: log.video) } } label: { pill }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Joins the call", bundle: .module))
                } else {
                    pill
                }

            case .unreadable(let count):
                Button { explaining = true } label: {
                    Pill {
                        Label {
                            count == 1 ? Text("A message could not be decrypted", bundle: .module) : Text("\(count) messages could not be decrypted", bundle: .module)
                        } icon: {
                            Image(systemName: "lock.slash")
                        }
                        .foregroundStyle(.systemMessageText)
                    }
                }
                .buttonStyle(.plain)
                .alert(Text("Not decrypted", bundle: .module), isPresented: $explaining) {
                    Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
                } message: {
                    Text("They were encrypted before this device was trusted, or for the sender's other devices only. Ask the sender to verify this device and send them again.", bundle: .module)
                }

            default:
                Pill { Text(verbatim: message.body).foregroundStyle(.systemMessageText) }
            }
        }
        .font(.systemPill)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.tight)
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
