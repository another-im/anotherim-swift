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
            .gesture(SharedPagingPan(isEnabled: isEnabled && tabs.count > 1, begins: begins, onChanged: changed, onEnded: ended))
    }

    /// away from the edges, which are the rows'; the mac's trackpad swipe from anywhere
    private func begins(_ start: CGPoint, _ view: UIView, _: Bool) -> Bool {
        SharedPagingPan.isMac || !ChatListSwipe.isAtEdge(start.x, width: view.bounds.width)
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
