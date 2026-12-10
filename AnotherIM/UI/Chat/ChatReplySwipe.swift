import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// What a finger's move from where it came down is, for the swipe to reply (style guide 4б): leftward and
/// twice as far across as along; rightward or twice as far along as across is not one (rightward is back);
/// between the two it waits, and a move still undecided past `reach` is the list's.
enum ChatReplySwipeRule {
    enum Verdict: Equatable {
        case swipe
        case notASwipe
        case undecided
    }

    /// the least move that says anything
    static let slop: CGFloat = 2
    static let reach: CGFloat = 10
    /// where it fires, and the farthest the row goes
    static let trigger: CGFloat = 44
    static let travel: CGFloat = 60

    static func verdict(right: CGFloat, down: CGFloat) -> Verdict {
        let across = abs(right)
        let along = abs(down)
        if right > slop { return .notASwipe }
        if along > slop, along > across * 2 { return .notASwipe }
        if right < -slop, along * 2 < across { return .swipe }
        return max(across, along) > reach ? .notASwipe : .undecided
    }

    /// how far the row shows a pull of `distance`
    static func offset(_ distance: CGFloat) -> CGFloat {
        -min(max(0, distance), travel)
    }
}

/// A pan that begins only on a move the rule takes for a swipe and fails on any other at once; the list waits
/// for it, so one finger never moves both the row and the list.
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

/// The swipe on a whole row: `onChanged` hears the leftward distance, `onEnded` whether it went far enough.
struct ChatReplySwipeGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }

        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            isEnabled
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    let isEnabled: Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (Bool) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled)
    }

    func makeUIGestureRecognizer(context: Context) -> ChatReplySwipeRecognizer {
        let recognizer = ChatReplySwipeRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        recognizer.isSwipeAllowed = { [weak coordinator = context.coordinator] in coordinator?.isEnabled ?? false }
        return recognizer
    }

    func updateUIGestureRecognizer(_: ChatReplySwipeRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: ChatReplySwipeRecognizer, context: Context) {
        let distance = max(0, -(context.converter.localTranslation?.x ?? 0))
        switch recognizer.state {
        case .began, .changed: onChanged(distance)
        case .ended: onEnded(distance >= ChatReplySwipeRule.trigger)
        case .cancelled, .failed: onEnded(false)
        default: break
        }
    }
}

/// The long press that lifts a bubble with its menu (style guide 4в8): 0.4 s, and the bubble's frame in the
/// window, worked out at the press rather than followed while the list scrolls.
struct ChatLongPressGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }

        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            isEnabled
        }
    }

    static let duration: TimeInterval = 0.4

    let isEnabled: Bool
    /// the bubble's size, measured as it lays out
    let size: () -> CGSize
    let onPress: (CGRect) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled)
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = Self.duration
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        guard recognizer.state == .began else { return }
        let local = context.converter.localLocation
        let inWindow = recognizer.location(in: nil)
        onPress(CGRect(origin: CGPoint(x: inWindow.x - local.x, y: inWindow.y - local.y), size: size()))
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
