import SwiftUI
import UIKit

extension View {
    /// the list dragged sideways from its middle goes to the next or previous tab, as telegram's folders
    /// (ChatListContainerNode); a drag from an edge is left to the row, and an open row takes every drag.
    /// on the mac only a two-finger swipe on the trackpad does it: a mouse drag is the row's
    func chatListTabSwipe(tabs: [String], activeID: String, isEnabled: Bool, onSelect: @escaping (String) -> Void) -> some View {
        modifier(ChatListTabSwipe(tabs: tabs, activeID: activeID, isEnabled: isEnabled, onSelect: onSelect))
    }
}

private struct ChatListTabSwipe: ViewModifier {
    let tabs: [String]
    let activeID: String
    let isEnabled: Bool
    let onSelect: (String) -> Void

    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0

    private var index: Int? {
        tabs.firstIndex(of: activeID)
    }

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(ChatListTabPan(isEnabled: isEnabled && tabs.count > 1, onChanged: changed, onEnded: ended))
    }

    /// past the first or the last tab the list follows the finger a third as far
    private func changed(_ translation: CGFloat) {
        guard let index else { return }
        let beyond = (translation > 0 && index == 0) || (translation < 0 && index == tabs.count - 1)
        offset = beyond ? translation / 3 : translation
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        guard let index, width > 0 else { return settle() }
        let step = translation < 0 ? 1 : -1
        let target = index + step
        let far = abs(translation) > width / 4 || (abs(velocity) > ChatListSwipe.flingSpeed && (velocity < 0) == (step > 0))
        guard far, tabs.indices.contains(target) else { return settle() }
        withAnimation(.easeIn(duration: 0.12)) {
            offset = CGFloat(-step) * width
        } completion: {
            onSelect(tabs[target])
            offset = CGFloat(step) * width
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { offset = 0 }
        }
    }

    private func settle() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { offset = 0 }
    }
}

/// the list's horizontal pan: it begins only clearly sideways and away from the edges, and the scroll waits for it
private struct ChatListTabPan: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let translation = pan.translation(in: view)
            let motion = translation == .zero ? pan.velocity(in: view) : translation
            guard motion.x != 0, abs(motion.x) >= ChatListSwipe.axisRatio * abs(motion.y) else { return false }
            if ProcessInfo.processInfo.isMacCatalystApp { return true }
            let start = pan.location(in: view).x - translation.x
            return !ChatListSwipe.isAtEdge(start, width: view.bounds.width)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    let isEnabled: Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.allowedScrollTypesMask = .continuous
        if ProcessInfo.processInfo.isMacCatalystApp {
            recognizer.allowedTouchTypes = []
        }
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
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
