import SwiftUI
import UIKit

/// a list's sideways pan that pages it (the chat list's tabs, a card's media): it begins only clearly sideways
/// and where `begins` lets it, and the list's scroll waits for it. on the mac only a two-finger swipe on the
/// trackpad does it: a mouse drag is the rows'
struct SharedPagingPan: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var begins: (CGPoint, UIView, Bool) -> Bool

        init(isEnabled: Bool, begins: @escaping (CGPoint, UIView, Bool) -> Bool) {
            self.isEnabled = isEnabled
            self.begins = begins
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let translation = pan.translation(in: view)
            let motion = translation == .zero ? pan.velocity(in: view) : translation
            guard motion.x != 0, abs(motion.x) >= SharedPagingPan.axisRatio * abs(motion.y) else { return false }
            let location = pan.location(in: view)
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            return begins(start, view, motion.x < 0)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    /// the horizontal travel over the vertical that makes a drag sideways
    static let axisRatio: CGFloat = 2
    static let isMac = ProcessInfo.processInfo.isMacCatalystApp

    let isEnabled: Bool
    /// whether a drag from `start` (in the view's coordinates), leftwards or rightwards, pages
    let begins: (_ start: CGPoint, _ view: UIView, _ leftwards: Bool) -> Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled, begins: begins)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.allowedScrollTypesMask = .continuous
        if Self.isMac {
            recognizer.allowedTouchTypes = []
        }
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.begins = begins
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = context.converter.localTranslation?.x ?? 0
        switch recognizer.state {
        case .began, .changed:
            onChanged(translation)

        case .ended:
            onEnded(translation, context.converter.localVelocity?.x ?? 0)

        case .cancelled, .failed:
            onEnded(0, 0)

        default:
            break
        }
    }
}
