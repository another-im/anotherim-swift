import SwiftUI
import UIKit

/// A mouse's wheel turned over a row that scrolls only sideways moves it
/// sideways, down to the right, as a Mac's tab and filter bars do; on its
/// own the row hears only a sideways wheel or Shift. On the Mac and on an
/// iPad with a mouse; a phone has no wheel. A row that fits leaves the wheel
/// to what is under it, the chat list.
struct WheelScrollsSideways: ViewModifier {
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var maxOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                [
                    geometry.contentOffset.x,
                    max(0, geometry.contentSize.width + geometry.contentInsets.leading
                        + geometry.contentInsets.trailing - geometry.containerSize.width)
                ]
            } action: { _, values in
                offset = values[0]
                maxOffset = values[1]
            }
            .gesture(WheelGesture(canScroll: maxOffset > 0) { delta in
                let x = Self.offset(offset, wheel: delta, max: maxOffset)
                guard x != offset else { return }
                offset = x
                position.scrollTo(x: x)
            })
    }

    /// the wheel's down is a negative translation, the row's right a larger offset; no further than its ends
    static func offset(_ offset: CGFloat, wheel delta: CGFloat, max maxOffset: CGFloat) -> CGFloat {
        min(max(offset - delta, 0), maxOffset)
    }
}

extension View {
    func wheelScrollsSideways() -> some View {
        modifier(WheelScrollsSideways())
    }
}

/// A pan that hears the wheel alone (`allowedScrollTypesMask`, no touch
/// type), so a click, a drag or a finger never starts it; it reports each
/// step's vertical move. The other scroll views' pans wait for it to fail,
/// so over the row the list under it does not scroll as well.
private struct WheelGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canScroll: Bool
        var last: CGFloat = 0

        init(canScroll: Bool) {
            self.canScroll = canScroll
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard canScroll, let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let translation = pan.translation(in: pan.view)
            // sideways already scrolls the row by itself
            return abs(translation.y) > abs(translation.x)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    let canScroll: Bool
    let onScroll: (CGFloat) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(canScroll: canScroll)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.allowedScrollTypesMask = .discrete
        recognizer.allowedTouchTypes = []
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.canScroll = canScroll
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let y = recognizer.translation(in: recognizer.view).y
        switch recognizer.state {
        case .began:
            context.coordinator.last = 0
            onScroll(y)
            context.coordinator.last = y

        case .changed:
            onScroll(y - context.coordinator.last)
            context.coordinator.last = y

        default:
            context.coordinator.last = 0
        }
    }
}
