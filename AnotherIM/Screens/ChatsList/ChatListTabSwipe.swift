import SwiftUI
import UIKit

extension View {
    /// The list dragged sideways from its middle goes to the next or previous tab, as Telegram's folders
    /// (ChatListContainerNode); a drag from an edge is left to the row, and an open row takes every drag.
    /// On the Mac only a two-finger swipe on the trackpad does it: a mouse drag is the row's.
    /// The tab the list goes to is drawn beside it while it moves (`neighbor`), scrolled as far.
    func chatListTabSwipe(
        tabs: [String],
        activeID: String,
        isEnabled: Bool,
        onSelect: @escaping (String) -> Void,
        @ViewBuilder neighbor: @escaping (String) -> some View
    ) -> some View {
        modifier(ChatListTabSwipe(tabs: tabs, activeID: activeID, isEnabled: isEnabled, onSelect: onSelect, neighbor: neighbor))
    }
}

private struct ChatListTabSwipe<Neighbor: View>: ViewModifier {
    /// How far the list is scrolled, kept where writing it redraws nothing: it is read only while a
    /// swipe draws the neighbour, so a plain scroll costs no update of the list's modifier.
    private final class ScrollTop {
        var value: CGFloat = 0
    }

    let tabs: [String]
    let activeID: String
    let isEnabled: Bool
    let onSelect: (String) -> Void
    let neighbor: (String) -> Neighbor

    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var scrolled = ScrollTop()

    private var index: Int? {
        tabs.firstIndex(of: activeID)
    }

    /// The tab beside the list, on the side it is dragged from; none past the first or the last.
    private var side: Int? {
        guard let index, offset != 0 else { return nil }
        let next = offset < 0 ? index + 1 : index - 1
        return tabs.indices.contains(next) ? next : nil
    }

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay(alignment: .top) {
                if let side, let index {
                    neighbor(tabs[side])
                        .offset(y: -scrolled.value)
                        .frame(width: width)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .clipped()
                        .offset(x: offset + (side > index ? width : -width))
                        .allowsHitTesting(false)
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { [scrolled] _, top in
                scrolled.value = max(0, top)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(SharedPagingPan(isEnabled: isEnabled && tabs.count > 1, begins: begins, onChanged: changed, onEnded: ended))
    }

    /// Away from the edges, which are the rows'; the Mac's trackpad swipe from anywhere.
    private func begins(_ start: CGPoint, _ view: UIView, _: Bool) -> Bool {
        SharedPagingPan.isMac || !ChatListSwipe.isAtEdge(start.x, width: view.bounds.width)
    }

    /// Past the first or the last tab the list follows the finger a third as far.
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
        // The page goes on to the tab beside it, drawn there all along; then that tab is the list.
        withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) {
            offset = CGFloat(-step) * width
        } completion: {
            onSelect(tabs[target])
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { offset = 0 }
        }
    }

    private func settle() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { offset = 0 }
    }
}
