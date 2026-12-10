import SwiftUI
import UIKit

/// Where a card's media tabs are in its list, read from the list itself: how much room to leave under a short tab so
/// the list can still bring the tabs up under the bar, and a tab changed with the tabs there (or the media under them
/// on screen) keeps them there, where the list, its rows swapped for fewer, fell back to show its own end and left
/// the tabs at the foot of the screen.
@MainActor
final class ContactMediaPlace: ObservableObject {
    private weak var probe: UIView?
    private weak var scrollView: UIScrollView?
    private var observations: [NSKeyValueObservation] = []
    /// the tabs' top in the list's content, kept once they leave the screen
    private var tabsY: CGFloat?
    private var holdsTabs = false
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
        guard let probe, probe.window != nil, let scrollView else { return }
        tabsY = probe.convert(probe.bounds, to: scrollView).minY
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
