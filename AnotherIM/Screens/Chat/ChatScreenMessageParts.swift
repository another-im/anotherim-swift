import SwiftUI
import UIKit

// MARK: - Call log row
/// A call that ended, as its history row records it (`content.type == "call"`,
/// C19 / the JS `call-log-row`): the phrase, the duration when it connected.
struct ChatCallLogView: View {
    let call: TackyCallLog
    let date: Date
    let isOwn: Bool
    /// One centred line in the secondary ink, Signal's system message (ChatPaneStyle.plainSystemRows).
    var plain = false

    var body: some View {
        if plain {
            plainLine
        } else {
            card
        }
    }

    private var plainLine: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)
            Text(ChatMessagePreview.callPhrase(call))
            Text(ChatDateFormatting.timeOfDayFormatter.string(from: date))
            if call.durationMilliseconds > 0 {
                Text(durationText)
            }
        }
        .font(SharedStyle.Fonts.body3)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .padding(.vertical, SharedStyle.Platform.web(6))
    }

    private var card: some View {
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

/// A bubble: every corner round, or with the phone's tail the one by the author's side square.
struct ChatMessageBubble: Shape {
    let isOwn: Bool
    var cornerRadius: CGFloat = SharedStyle.CornerRadius.default
    var hasTail = true

    func path(in rect: CGRect) -> Path {
        guard hasTail else {
            return Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        }
        return Path(
            UIBezierPath(
                roundedRect: rect,
                byRoundingCorners: isOwn
                    ? [.topLeft, .topRight, .bottomLeft]
                    : [.topLeft, .topRight, .bottomRight],
                cornerRadii: .init(width: cornerRadius, height: cornerRadius)
            ).cgPath
        )
    }
}

/// A bubble no wider than a share of its row (Signal's), or than `cap`;
/// without a share, the plain `cap` the phone has always had.
struct BubbleWidthLimit: ViewModifier {
    let fraction: CGFloat?
    let cap: CGFloat
    let isOwn: Bool

    func body(content: Content) -> some View {
        if let fraction {
            FractionalWidthLayout(fraction: fraction, cap: cap) { content }
        } else {
            content.frame(maxWidth: cap, alignment: isOwn ? .trailing : .leading)
        }
    }
}

/// Offers its one child `fraction` of the width it is offered, at most `cap`.
struct FractionalWidthLayout: Layout {
    let fraction: CGFloat
    let cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        return child.sizeThatFits(childProposal(proposal))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: childProposal(proposal))
    }

    func childProposal(_ proposal: ProposedViewSize) -> ProposedViewSize {
        let width = proposal.width.map { min($0 * fraction, cap) } ?? cap
        return ProposedViewSize(width: width, height: proposal.height)
    }
}
