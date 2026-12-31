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

/// A page to go to as a swipe goes there, asked from outside (a tab tapped again); `serial` tells one ask from the next.
struct KitPageGo<ID: Hashable>: Equatable {
    let page: ID
    let serial: Int
}

/// Where pages swiped through stand; one for every view of the same pages that follows the finger.
@MainActor
final class KitPageOffset: ObservableObject {
    @Published var x: CGFloat = 0
    var width: CGFloat = 0
}

/// How far each page is scrolled, kept while the screen lives; no view watches it, so a scroll redraws nothing.
@MainActor
final class KitPageTops<ID: Hashable> {
    private var shown: ID
    private var tops: [ID: CGFloat] = [:]

    init(shown: ID) {
        self.shown = shown
    }

    /// `page` stands where it was left, at its start the first time
    func top(of page: ID) -> CGFloat {
        tops[page] ?? 0
    }

    /// the list tells its offset before it is known to show another page: that offset is no page's own
    func scrolled(_ page: ID, to top: CGFloat) {
        guard page == shown else { return }
        tops[page] = max(0, top)
    }

    func show(_ page: ID) -> CGFloat {
        shown = page
        return top(of: page)
    }
}

extension View {
    /// The list dragged sideways from its middle goes to the next or the previous page (a workspace's tabs); a
    /// drag from an edge is the row's (`KitSwipeRow` under `kitSwipeEdgesOnly`). The list follows the finger, a third as
    /// far past the first or the last page. Each page keeps its own place (`KitPageTops`), and the page it goes to
    /// (`neighbor`, a scroll's content) is drawn beside it at that place while it moves; let go past a quarter of
    /// the width (or flung) the two go on until that page fills the screen, and then it is the list. On the Mac only
    /// a two-finger swipe on the trackpad does it. `goTo` slides to a page the same way, straight to it however far.
    func kitPageSwipe<ID: Hashable>(
        pages: [ID],
        selection: ID,
        isEnabled: Bool = true,
        goTo: KitPageGo<ID>? = nil,
        onSelect: @escaping (ID) -> Void,
        @ViewBuilder neighbor: @escaping (ID) -> some View
    ) -> some View {
        modifier(KitOwnPageSwipe(pages: pages, selection: selection, isEnabled: isEnabled, goTo: goTo, onSelect: onSelect, neighbor: neighbor))
    }

    /// One of several views over the same pages (a card's media rows, style guide 4в0): each takes the swipe across
    /// its whole width, only toward a page that is there, so a swipe right on the first is "back"; they follow the
    /// finger together, each cut to its own bounds, slide out and the next page slides in from the other side.
    func kitPageSwipe<ID: Hashable>(pages: [ID], selection: ID, sharing offset: KitPageOffset, onSelect: @escaping (ID) -> Void) -> some View {
        modifier(KitPageSwipe(pages: pages, selection: selection, isEnabled: true, onSelect: onSelect, offset: offset, neighbor: nil as ((ID) -> EmptyView)?))
    }
}

private struct KitOwnPageSwipe<ID: Hashable, Neighbor: View>: ViewModifier {
    let pages: [ID]
    let selection: ID
    let isEnabled: Bool
    let goTo: KitPageGo<ID>?
    let onSelect: (ID) -> Void
    let neighbor: (ID) -> Neighbor

    @StateObject private var offset = KitPageOffset()
    @State private var tops: KitPageTops<ID>
    @State private var position = ScrollPosition()

    init(pages: [ID], selection: ID, isEnabled: Bool, goTo: KitPageGo<ID>?, onSelect: @escaping (ID) -> Void, neighbor: @escaping (ID) -> Neighbor) {
        self.pages = pages
        self.selection = selection
        self.isEnabled = isEnabled
        self.goTo = goTo
        self.onSelect = onSelect
        self.neighbor = neighbor
        _tops = State(initialValue: KitPageTops(shown: selection))
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, top in
                // a search's results are no page
                if isEnabled { tops.scrolled(selection, to: top) }
            }
            .modifier(KitPageSwipe(pages: pages, selection: selection, isEnabled: isEnabled, onSelect: onSelect, offset: offset, neighbor: besides, goTo: goTo))
            .onChange(of: selection) { _, page in
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { position.scrollTo(y: tops.show(page)) }
            }
    }

    private func besides(_ page: ID) -> some View {
        ScrollView { neighbor(page) }
            .scrollPosition(.constant(ScrollPosition(y: tops.top(of: page))))
            .id(page)
    }
}

private struct KitPageSwipe<ID: Hashable, Neighbor: View>: ViewModifier {
    let pages: [ID]
    let selection: ID
    let isEnabled: Bool
    let onSelect: (ID) -> Void
    @ObservedObject var offset: KitPageOffset
    /// the page drawn beside the list; none where several views share the pages
    let neighbor: ((ID) -> Neighbor)?
    var goTo: KitPageGo<ID>?

    /// the page `goTo` slides to, beside the list until it lands
    @State private var going: Int?

    private var shared: Bool {
        neighbor == nil
    }

    private var index: Int? {
        pages.firstIndex(of: selection)
    }

    /// the page beside the list, on the side it is dragged from; none past the first or the last
    private var side: Int? {
        if let going { return going }
        guard let index, offset.x != 0 else { return nil }
        let next = offset.x < 0 ? index + 1 : index - 1
        return pages.indices.contains(next) ? next : nil
    }

    func body(content: Content) -> some View {
        Group {
            if let neighbor {
                content
                    .offset(x: offset.x)
                    .overlay(alignment: .top) {
                        if let side, let index {
                            neighbor(pages[side])
                                .frame(width: offset.width)
                                .offset(x: offset.x + (side > index ? offset.width : -offset.width))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .onChange(of: goTo) { _, request in
                        if let request { slide(to: request.page) }
                    }
            } else {
                content
                    .offset(x: offset.x)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { offset.width = $0 }
        .gesture(KitPagePan(isEnabled: isEnabled && pages.count > 1, wholeWidth: shared, begins: shared ? { begins(leftwards: $0) } : nil, onChanged: changed, onEnded: ended))
    }

    private func begins(leftwards: Bool) -> Bool {
        guard let index else { return false }
        return pages.indices.contains(index + (leftwards ? 1 : -1))
    }

    private func changed(_ translation: CGFloat) {
        guard let index else { return }
        let beyond = (translation > 0 && index == 0) || (translation < 0 && index == pages.count - 1)
        offset.x = beyond ? translation / 3 : translation
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        let width = offset.width
        guard let index, width > 0 else { return settle() }
        let step = translation < 0 ? 1 : -1
        let target = index + step
        let far = abs(translation) > width / 4 || (abs(velocity) > KitSwipe.flingSpeed && (velocity < 0) == (step > 0))
        guard far, pages.indices.contains(target) else { return settle() }
        guard shared else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) {
                offset.x = CGFloat(-step) * width
            } completion: {
                onSelect(pages[target])
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { offset.x = 0 }
            }
            return
        }
        withAnimation(.easeIn(duration: SharedStyle.Motion.quick)) {
            offset.x = CGFloat(-step) * width
        } completion: {
            onSelect(pages[target])
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { offset.x = CGFloat(step) * width }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) { offset.x = 0 }
        }
    }

    /// as a swipe that lands: the list and the page beside it go on until that page fills the screen
    private func slide(to page: ID) {
        guard going == nil, let index, let target = pages.firstIndex(of: page), target != index else { return }
        let width = offset.width
        guard width > 0 else { return onSelect(page) }
        going = target
        withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) {
            offset.x = target < index ? width : -width
        } completion: {
            onSelect(page)
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                offset.x = 0
                going = nil
            }
        }
    }

    private func settle() {
        withAnimation(KitSwipe.settle) { offset.x = 0 }
    }
}

/// The page swipe's pan: clearly sideways, away from the edges unless it takes the whole width, where `begins`
/// lets it (told whether it goes leftwards), and the list's scroll waits for it.
private struct KitPagePan: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var wholeWidth = false
        var begins: ((_ leftwards: Bool) -> Bool)?

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let translation = pan.translation(in: view)
            let motion = translation == .zero ? pan.velocity(in: view) : translation
            guard motion.x != 0, abs(motion.x) >= KitSwipe.axisRatio * abs(motion.y) else { return false }
            if let begins, !begins(motion.x < 0) { return false }
            return SharedStyle.isMac || wholeWidth || !KitSwipe.isAtEdge(pan.location(in: view).x - translation.x, width: view.bounds.width)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    let isEnabled: Bool
    var wholeWidth = false
    var begins: ((_ leftwards: Bool) -> Bool)?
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
        context.coordinator.wholeWidth = wholeWidth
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
