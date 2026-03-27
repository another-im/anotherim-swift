import SwiftUI

/// A shared coordinate-space name used by `InfiniteView` and `InfiniteList`.
///
/// Every row reports its frame in this coordinate space. That gives us a stable
/// frame expressed in *content coordinates*, not viewport coordinates.
///
/// Why does that matter?
/// Because the viewport itself moves during scrolling, but the content-space
/// frame of a row is exactly what we need to compare "before prepend" and
/// "after prepend" positions of the same anchor row.
let infiniteViewContentCoordinateSpaceName = "InfiniteViewContentCoordinateSpace"

/// A small imperative command surface exposed by `InfiniteView`.
///
/// This is intentionally tiny. Chat-like lists usually need only:
/// - jump to the top
/// - jump to the bottom
///
/// Everything else should remain data-driven when possible.
enum InfiniteViewAction: Equatable {
    case top(animated: Bool)
    case bottom(animated: Bool)
}

/// A one-shot request to adjust the vertical content offset.
///
/// The anchor-preservation algorithm computes one exact delta after a prepend.
/// `InfiniteView` consumes the delta once and then clears the request.
///
/// `id` is important: two consecutive compensations may have the same `deltaY`.
/// Without a unique identifier SwiftUI could treat them as equivalent state and
/// skip the second update.
struct InfiniteViewCompensation: Identifiable, Equatable {
    let id = UUID()
    let deltaY: CGFloat
}

/// The current viewport and content metrics expressed in content coordinates.
///
/// `visibleRect.minY` is the top edge of the viewport measured inside the full
/// scroll content. This is the key value used when selecting the anchor row.
struct InfiniteViewScrollMetrics: Equatable {
    let visibleRect: CGRect
    let contentSize: CGSize
    let contentInset: UIEdgeInsets
}

/// A `UIScrollView` bridge that hosts arbitrary SwiftUI content.
///
/// This type exists because chat-like infinite scrolling still requires a few
/// imperative primitives that are hard to express with pure SwiftUI alone:
///
/// - precise content offset control
/// - edge proximity detection
/// - one-shot offset compensation after prepending rows
/// - continuous reporting of viewport metrics back to SwiftUI
struct InfiniteView<Content: View>: UIViewRepresentable {
    @Binding var action: InfiniteViewAction?
    @Binding var compensation: InfiniteViewCompensation?

    var edgeInsets: EdgeInsets = .zero
    let content: () -> Content
    let onApproachingEdge: (Edge) async -> Void
    let onScrollMetricsChanged: (InfiniteViewScrollMetrics) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context _: Context) -> HostedScrollView {
        let scrollView = HostedScrollView(
            content: wrappedContent,
            onApproachingEdge: onApproachingEdge
        )
        scrollView.onScrollMetricsChanged = onScrollMetricsChanged
        return scrollView
    }

    func updateUIView(_ scrollView: HostedScrollView, context: Context) {
        // Refresh closures and content on every SwiftUI update.
        scrollView.onApproachingEdge = onApproachingEdge
        scrollView.onScrollMetricsChanged = onScrollMetricsChanged
        scrollView.updateView(edgeInsets: edgeInsets, content: wrappedContent)

        // Consume a one-shot scroll action.
        if let action, context.coordinator.lastAppliedAction != action {
            context.coordinator.lastAppliedAction = action

            switch action {
            case .top(let animated):
                scrollView.scrollToTop(animated: animated)

            case .bottom(let animated):
                scrollView.scrollToBottom(animated: animated)
            }

            DispatchQueue.main.async {
                self.action = nil
                context.coordinator.lastAppliedAction = nil
            }
        }

        // Consume a one-shot offset compensation.
        if let compensation, context.coordinator.lastAppliedCompensationID != compensation.id {
            context.coordinator.lastAppliedCompensationID = compensation.id
            scrollView.adjustContentOffset(by: compensation.deltaY)

            DispatchQueue.main.async {
                self.compensation = nil
            }
        }
    }

    /// Wrap the caller's content into a named coordinate space so child rows can
    /// report their frames in full content coordinates.
    private func wrappedContent() -> some View {
        content()
            .coordinateSpace(name: infiniteViewContentCoordinateSpaceName)
    }

    final class Coordinator {
        var lastAppliedAction: InfiniteViewAction?
        var lastAppliedCompensationID: UUID?
    }

    final class HostedScrollView: UIScrollView, UIScrollViewDelegate {
        private let host: UIHostingController<AnyView>

        var onApproachingEdge: (Edge) async -> Void
        var onScrollMetricsChanged: (InfiniteViewScrollMetrics) -> Void = { _ in }

        /// Prevents overlapping "load more" requests while the previous one is
        /// still in flight.
        private var edgeLock = false

        /// Prevents programmatic offset changes from recursively triggering edge
        /// loading. This is important during anchor compensation.
        private var suppressEdgeTest = false

        init<HostedContent: View>(
            content: @escaping () -> HostedContent,
            onApproachingEdge: @escaping (Edge) async -> Void
        ) {
            host = UIHostingController(rootView: AnyView(content()))
            self.onApproachingEdge = onApproachingEdge
            super.init(frame: .zero)

            delegate = self
            alwaysBounceVertical = true
            keyboardDismissMode = .interactive
            contentInsetAdjustmentBehavior = .never

            host.view.backgroundColor = .clear
            host.view.autoresizingMask = [.flexibleWidth]
            addSubview(host.view)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            preconditionFailure("init(coder:) is not supported")
        }

        /// Rebuild the hosted SwiftUI subtree and measure its height for the
        /// current viewport width.
        ///
        /// Dynamic-height rows are the entire reason this variant exists, so the
        /// measurement path must be width-aware.
        fileprivate func updateView<HostedContent: View>(
            edgeInsets: EdgeInsets,
            content: () -> HostedContent
        ) {
            host.rootView = AnyView(content())

            let targetWidth = max(bounds.width, 1)
            let targetSize = CGSize(
                width: targetWidth,
                height: UIView.layoutFittingCompressedSize.height
            )
            let measuredSize = host.sizeThatFits(in: targetSize)
            let hostedHeight = measuredSize.height

            // If content is shorter than the viewport, add top inset so the list
            // visually stays attached to the bottom. This feels more natural for
            // chat history than pinning short content to the top.
            let blankSpace = max(
                0,
                pageHeight - hostedHeight - edgeInsets.top - edgeInsets.bottom
            )

            var uiInsets = edgeInsets.uiEdgeInsets
            uiInsets.top += blankSpace

            contentInset = uiInsets
            contentSize = CGSize(width: targetWidth, height: hostedHeight)
            host.view.frame = CGRect(
                origin: .zero,
                size: CGSize(width: targetWidth, height: hostedHeight)
            )

            emitScrollMetrics()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            emitScrollMetrics()
        }

        // MARK: - UIScrollViewDelegate

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === self else { return }
            emitScrollMetrics()

            // Only user-driven movement should trigger edge loading.
            guard !suppressEdgeTest else { return }
            guard isTracking || isDragging || isDecelerating else { return }
            edgeTest()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard scrollView === self else { return }
            if !decelerate {
                emitScrollMetrics()
                edgeTest()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard scrollView === self else { return }
            emitScrollMetrics()
            edgeTest()
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            guard scrollView === self else { return }
            emitScrollMetrics()
            edgeTest()
        }

        // MARK: - Imperative positioning

        fileprivate func scrollToTop(animated: Bool) {
            setContentOffset(
                CGPoint(x: contentOffset.x, y: -adjustedContentInset.top),
                animated: animated
            )

            if !animated {
                emitScrollMetrics()
                edgeTest()
            }
        }

        fileprivate func scrollToBottom(animated: Bool) {
            setContentOffset(
                CGPoint(x: contentOffset.x, y: bottomContentOffsetY),
                animated: animated
            )

            if !animated {
                emitScrollMetrics()
                edgeTest()
            }
        }

        /// Apply a one-shot vertical offset correction.
        ///
        /// If the preserved anchor row moved down by +240 points after prepending
        /// older messages, we move the viewport down by the same +240 points.
        /// That keeps the anchor row visually fixed on screen.
        fileprivate func adjustContentOffset(by deltaY: CGFloat) {
            guard abs(deltaY) > 0.5 else { return }

            suppressEdgeTest = true
            setContentOffset(
                CGPoint(x: contentOffset.x, y: contentOffset.y + deltaY),
                animated: false
            )
            emitScrollMetrics()
            suppressEdgeTest = false
        }

        // MARK: - Edge loading

        private func edgeTest(recurse: Int = 0) {
            guard !suppressEdgeTest else { return }
            guard !edgeLock else { return }
            guard recurse < 4 else { return }

            // A fairly generous threshold gives the fetcher time to react before
            // the user literally touches the edge.
            let vicinity = max(bounds.height / 2, 200)

            if isCloseToTop(within: vicinity) {
                edgeLock = true
                Task { @MainActor in
                    await onApproachingEdge(.top)
                    edgeLock = false
                    edgeTest(recurse: recurse + 1)
                }
            } else if isCloseToBottom(within: vicinity) {
                edgeLock = true
                Task { @MainActor in
                    await onApproachingEdge(.bottom)
                    edgeLock = false
                    edgeTest(recurse: recurse + 1)
                }
            }
        }

        private func isCloseToTop(within offset: CGFloat) -> Bool {
            contentOffset.y + adjustedContentInset.top <= offset
        }

        private func isCloseToBottom(within offset: CGFloat) -> Bool {
            bottomContentOffsetY - contentOffset.y <= offset
        }

        private var bottomContentOffsetY: CGFloat {
            max(
                contentSize.height - bounds.height + adjustedContentInset.bottom,
                -adjustedContentInset.top
            )
        }

        private var pageHeight: CGFloat {
            bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
        }

        /// Translate UIKit scroll state into content-coordinate metrics and push
        /// them back to SwiftUI.
        private func emitScrollMetrics() {
            let visibleRect = CGRect(
                x: 0,
                y: contentOffset.y + adjustedContentInset.top,
                width: bounds.width,
                height: max(0, bounds.height - adjustedContentInset.top - adjustedContentInset.bottom)
            )

            onScrollMetricsChanged(
                InfiniteViewScrollMetrics(
                    visibleRect: visibleRect,
                    contentSize: contentSize,
                    contentInset: adjustedContentInset
                )
            )
        }
    }
}

private extension EdgeInsets {
    var uiEdgeInsets: UIEdgeInsets {
        UIEdgeInsets(
            top: top,
            left: leading,
            bottom: bottom,
            right: trailing
        )
    }
}
