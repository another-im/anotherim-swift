import UIKit

@MainActor
final class KeyboardListener {
    struct Event: Sendable {
        let endFrame: CGRect
        let duration: TimeInterval
        let curve: UIView.AnimationCurve
    }

    func events() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                for await notification in NotificationCenter.default.notifications(
                    named: UIResponder.keyboardWillChangeFrameNotification,
                    object: nil
                ) {
                    guard
                        let userInfo = notification.userInfo,
                        let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                        let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval,
                        let curveRaw = userInfo[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int,
                        let curve = UIView.AnimationCurve(rawValue: curveRaw)
                    else { continue }

                    continuation.yield(.init(endFrame: endFrame, duration: duration, curve: curve))
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
