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

struct ChatMessageBubble: Shape {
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
