import SwiftUI
import UIKit

/// A chat list row dragged to the left closes its chat, as web's
/// `views/row-swipe.ts` (the user, 2026-11-04: "swipe from right to the
/// left should close the chat just like telegram"): the row follows the
/// finger over a red "Close" stripe; let go past `closeFraction` of the
/// row's width it runs the row's close; let go past half the button it
/// stays open on the button (tap it to close); short of that it springs
/// back. A room we are in asks first ("Leave and close…"): its row springs
/// back and the question comes up.
///
/// The drag is the swipe only when it is clearly horizontal once the finger
/// has moved (`axisRatio`, web's `swipeAxis`); one that starts vertical is
/// the list's scroll, a finger that rests is the row's long press (its
/// menu), and a tap still opens the chat. The list keeps one row open at a
/// time (`isOpen`, owned by the screen).
enum ChatListSwipe {
    /// Web's `CLOSE_FRACTION`: past this share of the row's width a release closes.
    static let closeFraction: CGFloat = 0.38
    /// Web's `AXIS_RATIO`: the horizontal travel that makes a drag the swipe.
    static let axisRatio: CGFloat = 2
    /// The width of the "Close" button a released row stays open on.
    static let revealWidth: CGFloat = 88
    /// A release faster than this (points a second) opens or shuts the row whatever its travel.
    static let flingSpeed: CGFloat = 500
}

/// A row with its swipe: the row moves over the stripe, the stripe's button closes.
struct ChatListSwipeToClose<Content: View>: View {
    let isEnabled: Bool
    let isOpen: Bool
    /// The row asks before it closes: a full swipe springs back first.
    let asks: Bool
    let onOpenChange: (Bool) -> Void
    let onClose: () -> Void
    @ViewBuilder let content: Content

    /// The row's offset while a finger drags it; nil at rest.
    @State private var dragOffset: CGFloat?
    @State private var width: CGFloat = 0
    /// Slid out, waiting for the list to drop the row.
    @State private var isGone = false

    private var restingOffset: CGFloat {
        if isGone { return -width }
        return isOpen && isEnabled ? -ChatListSwipe.revealWidth : 0
    }

    private var offset: CGFloat {
        dragOffset ?? restingOffset
    }

    private var isArmed: Bool {
        width > 0 && -offset >= ChatListSwipe.closeFraction * width
    }

    var body: some View {
        content
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < 0 {
                    stripe
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(
                ChatListSwipeGesture(
                    isEnabled: isEnabled,
                    isOpen: isOpen,
                    onBegan: began,
                    onChanged: changed,
                    onEnded: ended
                )
            )
            .sensoryFeedback(.impact(weight: .medium), trigger: isArmed) { _, armed in armed }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { dragOffset = nil }
            }
    }

    /// The red stripe under the row, as wide as the row has moved; its
    /// button is the open row's close.
    private var stripe: some View {
        Button(action: tappedClose) {
            VStack(spacing: 4) {
                Image(systemName: asks ? "rectangle.portrait.and.arrow.right" : "xmark")
                    .font(SharedStyle.Fonts.body2)
                Text(String(localized: "ChatsList.swipe.close", defaultValue: "Close"))
                    .font(SharedStyle.Fonts.sub1)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .frame(width: ChatListSwipe.revealWidth)
            .frame(maxHeight: .infinity)
            .frame(width: max(ChatListSwipe.revealWidth, -offset), alignment: isArmed ? .leading : .trailing)
            .background(SharedStyle.Colors.Status.red)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: -offset)
        .clipped()
        .animation(.snappy(duration: 0.18), value: isArmed)
        .accessibilityHidden(true)
    }

    private var settle: Animation {
        .spring(response: 0.28, dampingFraction: 0.86)
    }

    private func began() {
        // Another row open closes as this one starts to move.
        if !isOpen {
            withAnimation(settle) { onOpenChange(false) }
        }
    }

    private func changed(_ translation: CGFloat) {
        let start = isOpen ? -ChatListSwipe.revealWidth : 0
        dragOffset = max(-width, min(0, start + translation))
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat, _ cancelled: Bool) {
        let start = isOpen ? -ChatListSwipe.revealWidth : 0
        let travelled = -max(-width, min(0, start + translation))
        if !cancelled, width > 0, travelled >= ChatListSwipe.closeFraction * width {
            commit()
            return
        }
        // A fling decides open or shut; otherwise half the button does.
        let open: Bool
        if cancelled {
            open = isOpen
        } else if abs(velocity) > ChatListSwipe.flingSpeed {
            open = velocity < 0
        } else {
            open = travelled >= ChatListSwipe.revealWidth / 2
        }
        withAnimation(settle) {
            dragOffset = nil
            onOpenChange(open)
        }
    }

    private func tappedClose() {
        if asks {
            withAnimation(settle) { onOpenChange(false) }
            onClose()
        } else {
            commit()
        }
    }

    /// Slide the row out and close it; a row that asks springs back while the question is up.
    private func commit() {
        if asks {
            withAnimation(settle) {
                dragOffset = nil
                onOpenChange(false)
            }
            onClose()
            return
        }
        withAnimation(.easeOut(duration: 0.2)) {
            isGone = true
            dragOffset = nil
        } completion: {
            onOpenChange(false)
            onClose()
            // Still here (the close did not take): back in its place.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                withAnimation(settle) { isGone = false }
            }
        }
    }
}

/// The row's horizontal pan (UIKit, as the message bubble's reply swipe):
/// it begins only when the movement is clearly horizontal (leftward, or
/// either way on an open row), and the list's scroll waits for it to fail,
/// so a vertical drag scrolls at once and a horizontal one never scrolls.
private struct ChatListSwipeGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
        var isEnabled: Bool
        var isOpen: Bool

        init(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter, isEnabled: Bool, isOpen: Bool) {
            self.converter = converter
            self.isEnabled = isEnabled
            self.isOpen = isOpen
        }

        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            guard isEnabled else { return false }
            let translation = converter.localTranslation ?? .zero
            let motion = translation == .zero ? (converter.localVelocity ?? .zero) : translation
            guard motion.x != 0, abs(motion.x) >= ChatListSwipe.axisRatio * abs(motion.y) else { return false }
            return isOpen || motion.x < 0
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    let isEnabled: Bool
    let isOpen: Bool
    let onBegan: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (_ translation: CGFloat, _ velocity: CGFloat, _ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(converter: converter, isEnabled: isEnabled, isOpen: isOpen)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.isOpen = isOpen
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = context.converter.localTranslation?.x ?? 0
        switch recognizer.state {
        case .began:
            onBegan()
            onChanged(translation)

        case .changed:
            onChanged(translation)

        case .ended:
            onEnded(translation, context.converter.localVelocity?.x ?? 0, false)

        case .cancelled, .failed:
            onEnded(translation, 0, true)

        default:
            break
        }
    }
}
