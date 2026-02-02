@preconcurrency import UIKit

@MainActor
final class KeyboardListener {
    struct Event: Sendable {
        let endFrame: CGRect
        let duration: TimeInterval
        let curve: UIView.AnimationCurve
    }

    func events() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let willChange = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                queue: .main
            ) { notification in
                guard
                    let userInfo = notification.userInfo,
                    let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                    let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval,
                    let curveRaw = userInfo[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int,
                    let curve = UIView.AnimationCurve(rawValue: curveRaw)
                else {
                    return
                }
                continuation.yield(.init(endFrame: endFrame, duration: duration, curve: curve))
            }

            continuation.onTermination = { _ in
                NotificationCenter.default.removeObserver(willChange)
            }
        }
    }
}
