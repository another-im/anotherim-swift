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
        !(touch.view is UISlider) && !Self.isOnPagesPastTheFirst(touch.view)
    }

    /// on its first page a paged section waits for back, so a swipe right there is back, not a bounce
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let pages = other.view as? UIScrollView, pages.isPagingEnabled, other === pages.panGestureRecognizer else {
            return false
        }
        return pages.contentOffset.x <= pages.adjustedContentInset.left + 1
    }

    /// sections paged sideways (a page view's tabs) take a swipe right to their previous page;
    /// only on the first one is it back
    private static func isOnPagesPastTheFirst(_ view: UIView?) -> Bool {
        var view = view
        while let current = view {
            if let pages = current as? UIScrollView, pages.isPagingEnabled,
               pages.contentSize.width > pages.bounds.width + 1,
               pages.contentOffset.x > pages.adjustedContentInset.left + 1 {
                return true
            }
            view = current.superview
        }
        return false
    }
}
