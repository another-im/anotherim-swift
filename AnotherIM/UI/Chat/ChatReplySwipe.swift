import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// What a finger's move from where it came down is, for the swipe to reply.
enum ChatReplySwipeRule {
    enum Verdict: Equatable {
        case swipe
        case notASwipe
        case undecided
    }

    /// the least move that says anything
    static let slop: CGFloat = 2
    /// an undecided move this long is the list's
    static let reach: CGFloat = 10

    /// A swipe is leftward and twice as far across as along; a move twice as far along
    /// as across, or rightward, is not one; between the two it waits, not for long.
    static func verdict(right: CGFloat, down: CGFloat) -> Verdict {
        let across = abs(right)
        let along = abs(down)
        if right > slop { return .notASwipe }
        if along > slop, along > across * 2 { return .notASwipe }
        if right < -slop, along * 2 < across { return .swipe }
        return max(across, along) > reach ? .notASwipe : .undecided
    }
}

/// A pan that begins only on a move `ChatReplySwipeRule` takes for a swipe, and fails on the others
/// at once, so the list under it (which waits for it) scrolls without a swipe moving the row.
final class ChatReplySwipeRecognizer: UIPanGestureRecognizer {
    var isSwipeAllowed: () -> Bool = { true }
    private var isValidated = false
    private var firstLocation: CGPoint = .zero

    override func reset() {
        super.reset()
        isValidated = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard isSwipeAllowed(), let touch = touches.first else {
            state = .failed
            return
        }
        firstLocation = touch.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !isValidated, let touch = touches.first {
            let location = touch.location(in: view)
            switch ChatReplySwipeRule.verdict(right: location.x - firstLocation.x, down: location.y - firstLocation.y) {
            case .swipe:
                isValidated = true

            case .notASwipe:
                state = .failed
                return

            case .undecided:
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }
}

struct ChatReplyPanGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }

        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            isEnabled
        }

        /// the list waits for the swipe to fail, so one finger never moves both
        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView
        }
    }

    let isEnabled: Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (Bool) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled)
    }

    func makeUIGestureRecognizer(context: Context) -> ChatReplySwipeRecognizer {
        let gestureRecognizer = ChatReplySwipeRecognizer()
        gestureRecognizer.maximumNumberOfTouches = 1
        gestureRecognizer.delegate = context.coordinator
        gestureRecognizer.isSwipeAllowed = { [weak coordinator = context.coordinator] in
            coordinator?.isEnabled ?? false
        }
        return gestureRecognizer
    }

    func updateUIGestureRecognizer(_: ChatReplySwipeRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(
        _ gestureRecognizer: ChatReplySwipeRecognizer,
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

/// on the mac a double click on the row, the bubble and the width beside it, starts a reply;
/// on the words a double click still selects a word
struct ChatMacDoubleClickReply: ViewModifier {
    private static let isMac = ProcessInfo.processInfo.isMacCatalystApp

    let isEnabled: Bool
    let onReply: () -> Void

    func body(content: Content) -> some View {
        if Self.isMac {
            content.onTapGesture(count: 2) {
                if isEnabled { onReply() }
            }
        } else {
            content
        }
    }
}
