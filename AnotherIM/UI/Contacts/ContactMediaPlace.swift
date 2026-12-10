import SwiftUI
import UIKit

/// Where a card's media tabs are in its list, read from the list itself: how much room to leave under a short tab so
/// the list can still bring the tabs up under the bar, and a tab changed with the tabs there (or the media under them
/// on screen) keeps them there, where the list, its rows swapped for fewer, fell back to show its own end and left
/// the tabs at the foot of the screen.
@MainActor
final class ContactMediaPlace: ObservableObject {
    /// the tabs have scrolled up to the bar: a copy of them stays there (style guide 4в14)
    @Published private(set) var isPinned = false
    /// where the copy stands in the window: the tabs' row across the list and its height, at the foot of the bar,
    /// read from the list itself so the copy stands exactly where the row reaches the bar, in a sheet as well
    @Published private(set) var pinnedFrame: CGRect = .zero

    private weak var probe: UIView?
    private weak var scrollView: UIScrollView?
    private var observations: [NSKeyValueObservation] = []
    /// the tabs' top in the list's content, kept once they leave the screen
    private var tabsY: CGFloat?
    private var holdsTabs = false
    /// the tabs' swipe, laid on the list once it is found
    private weak var pager: ContactMediaPager?

    func connect(_ pager: ContactMediaPager) {
        self.pager = pager
        if let scrollView { pager.install(on: scrollView) }
    }

    /// the tabs' top in the list's content
    var tabsTop: CGFloat? {
        tabsY
    }
    private var holdTask: Task<Void, Never>?

    /// the tabs are under the bar, or near enough
    private var isAtTabs: Bool {
        guard let scrollView, let tabsY else { return false }
        return scrollView.contentOffset.y + scrollView.adjustedContentInset.top >= tabsY - SharedStyle.Space.x16
    }

    /// another tab is about to show
    func tabChanging() {
        holdsTabs = holdsTabs || isAtTabs
        measure()
        // the rows land within a moment; a later change of size is no tab's
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.holdsTabs = false
        }
    }

    fileprivate func attach(_ view: UIView) {
        probe = view
        guard view.window != nil else { return }
        if scrollView == nil {
            scrollView = sequence(first: view.superview, next: { $0?.superview }).compactMap { $0 as? UIScrollView }.first
            if let scrollView {
                pager?.install(on: scrollView)
                observations = [
                    scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                        MainActor.assumeIsolated { self?.measure() }
                    },
                    scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                        MainActor.assumeIsolated { self?.measureTabs() }
                    }
                ]
            }
        }
        measure()
    }

    private func measureTabs() {
        guard let scrollView else { return }
        if let probe, probe.window != nil {
            // the row's cell, not the tabs in it: the list keeps a row at least its minimum height
            let cell = sequence(first: probe as UIView, next: \.superview).first { $0 is UICollectionViewCell } ?? probe
            let row = cell.convert(cell.bounds, to: scrollView)
            tabsY = row.minY
            let barFoot = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
            let copy = scrollView.convert(CGRect(x: row.minX, y: barFoot, width: row.width, height: row.height), to: nil)
            if copy != pinnedFrame { pinnedFrame = copy }
        }
        guard let tabsY else { return }
        let pinned = scrollView.contentOffset.y + scrollView.adjustedContentInset.top > tabsY
        if pinned != isPinned { isPinned = pinned }
    }

    /// the room is laid under the list's content as its own inset, so the list's content size never counts it
    private func measure() {
        measureTabs()
        guard let scrollView, let tabsY else { return }
        let target = tabsY - scrollView.adjustedContentInset.top
        let bottom = scrollView.adjustedContentInset.bottom - scrollView.contentInset.bottom
        let room = max(0, target - (scrollView.contentSize.height - scrollView.bounds.height + bottom))
        if abs(room - scrollView.contentInset.bottom) > 0.5 {
            scrollView.contentInset.bottom = room
        }
        let end = scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        if holdsTabs, end >= target - 1 {
            holdsTabs = false
            if abs(scrollView.contentOffset.y - target) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: false)
            }
        }
    }
}

/// laid in the tabs' row, for their place in the list: a list row's place moves with no word to SwiftUI
struct ContactMediaPlaceProbe: UIViewRepresentable {
    final class Probe: UIView {
        var onLayout: () -> Void = {}

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onLayout()
        }
    }

    let place: ContactMediaPlace

    func makeUIView(context _: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        // after the pass that laid it out
        view.onLayout = { [weak place, weak view] in
            DispatchQueue.main.async {
                guard let place, let view else { return }
                place.attach(view)
            }
        }
        return view
    }

    func updateUIView(_: Probe, context _: Context) {}
}

/// What the card draws its tabs' copy from.
struct ContactMediaPinned {
    let viewModel: ContactAttachmentsViewModel
    let place: ContactMediaPlace
}

/// The tabs' copy under the card's bar while their own row has scrolled past it, on a strip of the card's ground
/// so the rows pass under it.
struct ContactMediaPinnedTabs: View {
    @ObservedObject var viewModel: ContactAttachmentsViewModel
    @ObservedObject var place: ContactMediaPlace
    @State private var own = KitWindowFrame()

    var body: some View {
        Color.clear
            .background(KitWindowFrameProbe(frame: own))
            .overlay(alignment: .topLeading) {
                let origin = own.rect.origin
                if place.isPinned, own.rect != .zero {
                    let frame = place.pinnedFrame.offsetBy(dx: -origin.x, dy: -origin.y)
                    ContactMediaTabs(viewModel: viewModel)
                        .frame(width: frame.width, height: frame.height)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        .padding(.leading, frame.minX)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.systemGroupedBackground))
                        .padding(.top, frame.minY)
                }
            }
    }
}
