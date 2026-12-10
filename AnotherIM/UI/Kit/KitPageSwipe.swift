import SwiftUI
import UIKit

extension KitSwipe {
    /// with pages to swipe under a list, a row moves only from this share of the width at each side, the middle
    /// pages (style guide 4в0; telegram's sixth felt too narrow, the user, 2026-11-25)
    static let edgeShare: CGFloat = 0.25

    static func isAtEdge(_ x: CGFloat, width: CGFloat) -> Bool {
        width > 0 && (x < width * edgeShare || x > width * (1 - edgeShare))
    }
}

extension View {
    /// The list dragged sideways from its middle goes to the next or the previous page (a workspace's tabs); a
    /// drag from an edge is the row's (`KitSwipeRow` under `kitSwipeEdgesOnly`). The list follows the finger, a third as
    /// far past the first or the last page. The page it goes to (`neighbor`) is drawn beside it while it moves,
    /// scrolled as far; let go past a quarter of the width (or flung) the two go on until that page fills the
    /// screen, and then it is the list. On the Mac only a two-finger swipe on the trackpad does it.
    func kitPageSwipe<ID: Hashable>(
        pages: [ID],
        selection: ID,
        isEnabled: Bool = true,
        onSelect: @escaping (ID) -> Void,
        @ViewBuilder neighbor: @escaping (ID) -> some View
    ) -> some View {
        modifier(KitPageSwipe(pages: pages, selection: selection, isEnabled: isEnabled, onSelect: onSelect, neighbor: neighbor))
    }
}

private struct KitPageSwipe<ID: Hashable, Neighbor: View>: ViewModifier {
    let pages: [ID]
    let selection: ID
    let isEnabled: Bool
    let onSelect: (ID) -> Void
    let neighbor: (ID) -> Neighbor

    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var scrolled: CGFloat = 0

    private var index: Int? {
        pages.firstIndex(of: selection)
    }

    /// the page beside the list, on the side it is dragged from; none past the first or the last
    private var side: Int? {
        guard let index, offset != 0 else { return nil }
        let next = offset < 0 ? index + 1 : index - 1
        return pages.indices.contains(next) ? next : nil
    }

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay(alignment: .top) {
                if let side, let index {
                    neighbor(pages[side])
                        .offset(y: -scrolled)
                        .frame(width: width)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .clipped()
                        .offset(x: offset + (side > index ? width : -width))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, top in
                scrolled = max(0, top)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(KitPagePan(isEnabled: isEnabled && pages.count > 1, onChanged: changed, onEnded: ended))
    }

    private func changed(_ translation: CGFloat) {
        guard let index else { return }
        let beyond = (translation > 0 && index == 0) || (translation < 0 && index == pages.count - 1)
        offset = beyond ? translation / 3 : translation
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        guard let index, width > 0 else { return settle() }
        let step = translation < 0 ? 1 : -1
        let target = index + step
        let far = abs(translation) > width / 4 || (abs(velocity) > KitSwipe.flingSpeed && (velocity < 0) == (step > 0))
        guard far, pages.indices.contains(target) else { return settle() }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) {
            offset = CGFloat(-step) * width
        } completion: {
            onSelect(pages[target])
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { offset = 0 }
        }
    }

    private func settle() {
        withAnimation(KitSwipe.settle) { offset = 0 }
    }
}

/// The page swipe's pan: clearly sideways, away from the edges, and the list's scroll waits for it.
private struct KitPagePan: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let translation = pan.translation(in: view)
            let motion = translation == .zero ? pan.velocity(in: view) : translation
            guard motion.x != 0, abs(motion.x) >= KitSwipe.axisRatio * abs(motion.y) else { return false }
            return SharedStyle.isMac || !KitSwipe.isAtEdge(pan.location(in: view).x - translation.x, width: view.bounds.width)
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
        if SharedStyle.isMac {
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
