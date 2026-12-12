import SwiftUI
import UIKit

/// The swipe between a card's media tabs (style guide 4в0): one pan on the card's whole list, taken by any clearly
/// sideways drag that starts on the tabs or under them, the empty room under a short tab included, and only toward a
/// tab that is there, so a swipe right on the first one is left to "back". The rows follow the finger; let go far or
/// fast enough, the next tab's rows (read ahead) come in from that side at once, so the next swipe never waits for
/// this one to settle. On the Mac only a two-finger swipe on the trackpad does it.
@MainActor
final class ContactMediaPager: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    weak var viewModel: ContactAttachmentsViewModel?
    weak var offset: KitPageOffset?
    weak var place: ContactMediaPlace?
    private weak var scrollView: UIScrollView?

    func install(on scrollView: UIScrollView) {
        guard self.scrollView !== scrollView else { return }
        self.scrollView = scrollView
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.allowedScrollTypesMask = .continuous
        if SharedStyle.isMac {
            pan.allowedTouchTypes = []
        }
        pan.delegate = self
        scrollView.addGestureRecognizer(pan)
    }

    private var tabs: [ContactAttachmentsTab] {
        ContactAttachmentsTab.allCases
    }

    private func target(leftwards: Bool) -> ContactAttachmentsTab? {
        guard let tab = viewModel?.tab, let index = tabs.firstIndex(of: tab) else { return nil }
        let next = index + (leftwards ? 1 : -1)
        return tabs.indices.contains(next) ? tabs[next] : nil
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer, let scrollView, let tabsTop = place?.tabsTop else { return false }
        let translation = pan.translation(in: scrollView)
        let motion = translation == .zero ? pan.velocity(in: scrollView) : translation
        guard motion.x != 0, abs(motion.x) >= KitSwipe.axisRatio * abs(motion.y) else { return false }
        guard pan.location(in: scrollView).y - translation.y >= tabsTop else { return false }
        return target(leftwards: motion.x < 0) != nil
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other.view is UIScrollView && other is UIPanGestureRecognizer
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard let scrollView, let offset else { return }
        let x = pan.translation(in: scrollView).x
        switch pan.state {
        case .began, .changed:
            offset.x = target(leftwards: x < 0) == nil ? x / 3 : x

        case .ended:
            let width = scrollView.bounds.width
            let velocity = pan.velocity(in: scrollView).x
            let step: CGFloat = x < 0 ? 1 : -1
            let far = abs(x) > width / 4 || (abs(velocity) > KitSwipe.flingSpeed && (velocity < 0) == (step > 0))
            guard far, let next = target(leftwards: x < 0) else { return settle() }
            viewModel?.tab = next
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { offset.x = x + step * width }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) { offset.x = 0 }

        case .cancelled, .failed:
            settle()

        default:
            break
        }
    }

    private func settle() {
        guard let offset else { return }
        withAnimation(KitSwipe.settle) { offset.x = 0 }
    }
}

/// a media row following the finger that swipes to the next tab, cut to its own bounds
private struct ContactMediaShift: ViewModifier {
    @ObservedObject var offset: KitPageOffset

    func body(content: Content) -> some View {
        content
            .offset(x: offset.x)
            .frame(maxWidth: .infinity)
            .clipped()
    }
}

extension View {
    func contactMediaShift(_ offset: KitPageOffset) -> some View {
        modifier(ContactMediaShift(offset: offset))
    }
}
