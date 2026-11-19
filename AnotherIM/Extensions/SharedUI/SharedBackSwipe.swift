import SwiftUI
import UIKit

/// the system's swipe back, from the edge and, on ios 26, from anywhere on the screen as in telegram:
/// a hidden navigation bar turns both off, and every screen with its own top bar hides it
struct SharedBackSwipe: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_: Controller, context _: Context) {}

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            attach()
        }

        private func attach() {
            guard let navigationController else { return }
            navigationController.interactivePopGestureRecognizer?.delegate = SharedBackSwipeDelegate.shared
            if #available(iOS 26.0, *) {
                navigationController.interactiveContentPopGestureRecognizer?.delegate = SharedBackSwipeDelegate.shared
            }
        }
    }
}

private final class SharedBackSwipeDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SharedBackSwipeDelegate()

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController = gestureRecognizer.view?.next as? UINavigationController else {
            return false
        }
        return navigationController.viewControllers.count > 1 && navigationController.transitionCoordinator == nil
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UISlider)
    }
}
