import SwiftUI
import UIKit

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

struct ChatReplyPanGesture: UIGestureRecognizerRepresentable {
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

/// The bubble: every corner rounded alike, no tail and nothing that
/// changes along a run (bubble-styles.ts `.bubble`, one `--radius-bubble`).
struct ChatMessageBubble: Shape {
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous).path(in: rect)
    }
}

// MARK: - Bubble column
/// Marks the bubble's foot line (the meta and the reactions), which
/// `ChatBubbleColumn` lays out across the bubble's whole width; the reply
/// quote over the words is laid out so too.
struct ChatBubbleFoot: LayoutValueKey {
    static let defaultValue = false
}

/// The inside of a bubble, top to bottom: each part at the leading edge in
/// its own width, as a block in anotherim-js; the bubble as wide as the
/// widest. The foot line is the exception: it adds only its own natural
/// width to that, then spans the whole, so its time sits at the bubble's
/// right for ours and its left for theirs with the reactions at the far
/// end (bubble-styles.ts `.meta`, message-row.ts `.reaction-foot`)
/// without widening a short bubble to the column's limit, as a stretching
/// frame in a stack would. `spacing` goes between the parts.
struct ChatBubbleColumn: Layout {
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = columnWidth(proposal, subviews)
        let inner = ProposedViewSize(width: width, height: nil)
        let height = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(inner).height }
        return CGSize(width: width, height: height + spacing * CGFloat(max(subviews.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let inner = ProposedViewSize(width: bounds.width, height: nil)
        var top = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(inner)
            let width = subview[ChatBubbleFoot.self] ? bounds.width : min(size.width, bounds.width)
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: size.height))
            top += size.height + spacing
        }
    }

    private func columnWidth(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let limit = proposal.width
        var width = CGFloat.zero
        for subview in subviews {
            if subview[ChatBubbleFoot.self] {
                let natural = subview.sizeThatFits(.unspecified).width
                width = max(width, limit.map { min(natural, $0) } ?? natural)
            } else {
                width = max(width, subview.sizeThatFits(ProposedViewSize(width: limit, height: nil)).width)
            }
        }
        return width
    }
}

// MARK: - Reactions
/// One kind of reaction on a row: its emoji, how many gave it, whether we did.
struct ChatReactionKind: Equatable {
    let emoji: String
    let count: Int
    let mine: Bool
    /// Who gave it, as libtacky lists them (JIDs or `room/nick`).
    var reactors: [String] = []

    /// The kinds given, most given first, an even count by the emoji
    /// (message-row.ts `reactionKinds`, which breaks it by arrival; a
    /// dictionary has none).
    static func kinds(_ reactions: [String: TackyReaction]) -> [ChatReactionKind] {
        reactions
            .filter { !$0.value.reactors.isEmpty || $0.value.mine }
            .map {
                ChatReactionKind(
                    emoji: $0.key,
                    count: max($0.value.reactors.count, $0.value.mine ? 1 : 0),
                    mine: $0.value.mine,
                    reactors: $0.value.reactors
                )
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.emoji < $1.emoji }
    }
}

/// The reactions on the bubble's foot line, as Telegram draws them: each
/// kind its emoji and how many gave it, the most given first, ours tinted;
/// a tap toggles ours. Three kinds at most stand side by side (the user,
/// 2026-11-09: "smaller ... all on one line"; 2026-11-10: the counter, "like
/// in telegram"); the rest fold into "+N", a tap on it the whole list.
/// Who gave a kind shows on hover, the system's tooltip a Mac draws over
/// the pointer (anotherim-js message-row.ts's `title`), and in the menu a
/// long press or a right-click opens, where a screen has no hover.
struct ChatReactionsPill: View {
    /// The kinds drawn before the rest fold into "+N".
    static let shownKinds = 3

    let kinds: [ChatReactionKind]
    let canReact: Bool
    /// The bubble's words' colour, for our own reaction's count.
    let tint: Color
    let onReact: (String) -> Void
    /// A reactor's name as the chat gives it ("You", a nick, the peer's name).
    var reactorName: (String) -> String = { $0 }

    var body: some View {
        let shown = kinds.prefix(kinds.count > Self.shownKinds ? Self.shownKinds - 1 : Self.shownKinds)
        let folded = kinds.dropFirst(shown.count)
        HStack(spacing: 4) {
            ForEach(Array(shown), id: \.emoji) { kind in
                Group {
                    if canReact {
                        Button {
                            onReact(kind.emoji)
                        } label: {
                            chip(kind)
                        }
                        .buttonStyle(.plain)
                    } else {
                        chip(kind)
                    }
                }
                .help(names(kind))
                .contextMenu {
                    Section(names(kind)) {
                        if canReact {
                            Button(
                                kind.mine
                                    ? String(localized: "Chat.reaction.remove", defaultValue: "Take back \(kind.emoji)")
                                    : String(localized: "Chat.reaction.add", defaultValue: "React \(kind.emoji) too")
                            ) {
                                onReact(kind.emoji)
                            }
                        }
                    }
                }
            }
            if !folded.isEmpty {
                Menu {
                    ForEach(kinds, id: \.emoji) { kind in
                        Button {
                            onReact(kind.emoji)
                        } label: {
                            if kind.mine {
                                Label("\(kind.emoji) \(names(kind))", systemImage: "checkmark")
                            } else {
                                Text("\(kind.emoji) \(names(kind))")
                            }
                        }
                        .disabled(!canReact)
                    }
                } label: {
                    capsule(mine: folded.contains(where: \.mine)) {
                        Text("+\(folded.count)")
                            .font(SharedStyle.Fonts.sub1)
                            .monospacedDigit()
                            .foregroundStyle(folded.contains(where: \.mine) ? tint : SharedStyle.Colors.Text.sub)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
            }
        }
    }

    /// "Ann, Reed" for a kind; ours first, as "You".
    private func names(_ kind: ChatReactionKind) -> String {
        var names = kind.reactors.map(reactorName)
        let you = String(localized: .chatMessageYou)
        names.removeAll { $0 == you }
        if kind.mine { names.insert(you, at: 0) }
        return names.joined(separator: ", ")
    }

    private func chip(_ kind: ChatReactionKind) -> some View {
        capsule(mine: kind.mine) {
            Text(kind.emoji)
                .font(SharedStyle.Fonts.scaled(14, relativeTo: .subheadline))
            Text(kind.count.formatted())
                .font(SharedStyle.Fonts.sub1)
                .monospacedDigit()
                .foregroundStyle(kind.mine ? tint : SharedStyle.Colors.Text.sub)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(names(kind))
    }

    private func capsule(mine: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(mine ? tint.opacity(0.14) : SharedStyle.Colors.Elements.inactive.opacity(0.08), in: Capsule())
        .contentShape(Capsule())
    }
}

// MARK: - Bubble width
/// The bubble's column: at most `fraction` of the width the row offers it
/// (the list's width less the row's padding and the avatar), as
/// `frame(maxWidth:alignment:)` would be with that maximum. The list's own
/// width, not the screen's: a narrow phone, a resized window on a Mac.
private struct ChatBubbleWidthLayout: Layout {
    /// anotherim-js's 78% (bubble-styles.ts `.bubble` max-width) of the room the row leaves.
    static let fraction: CGFloat = 0.78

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

struct ChatBubbleWidth: ViewModifier {
    let isOwn: Bool

    func body(content: Content) -> some View {
        ChatBubbleWidthLayout(alignment: isOwn ? .trailing : .leading) {
            content
        }
    }
}

// MARK: - Failed line
/// A send that did not get out: why, and the way to go again, under the
/// bubble where the tick alone said nothing (message-row.ts
/// `#failedLine`): libtacky's own words (`error`, since 1.1), else the
/// reason's, never a bare code, and Retry beside them. The menu's Retry is
/// two taps away and the mark alone does not say what went wrong.
struct ChatFailedLine: View {
    let message: TackyMessage
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Text(Self.reason(message))
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(SharedStyle.Colors.Status.red)
                .multilineTextAlignment(.trailing)
            if canRetry {
                Button(String(localized: .chatMessageActionsRetry), action: onRetry)
                    .font(SharedStyle.Fonts.sub1)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.mini)
                    .tint(SharedStyle.Colors.Status.red)
                    .accessibilityIdentifier("chat.message.retry")
            }
        }
        .padding(.horizontal, 6)
    }

    /// Why it failed, in words (message-row.ts `failReasonText`).
    static func reason(_ message: TackyMessage) -> String {
        if !message.error.isEmpty { return message.error }
        switch message.failReason {
        case "upload":
            return String(localized: "Chat.message.failed.upload", defaultValue: "Upload failed")

        case "encrypt":
            return String(localized: "Chat.message.failed.encrypt", defaultValue: "Could not encrypt")

        case "policy-violation":
            return String(localized: "Chat.message.failed.refused", defaultValue: "The server refused it")

        case "too-large":
            return String(localized: "Chat.message.failed.tooLarge", defaultValue: "Too long for your server")

        case "delivery":
            return String(localized: "Chat.message.failed.delivery", defaultValue: "Could not deliver")

        case "declined":
            return String(localized: "Chat.message.failed.declined", defaultValue: "Declined by the contact")

        default:
            return String(localized: "Chat.message.failed.notSent", defaultValue: "Not sent")
        }
    }
}
