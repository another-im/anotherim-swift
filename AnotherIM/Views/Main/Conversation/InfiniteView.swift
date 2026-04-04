import SwiftUI

// MARK: - Types
/// A shared coordinate-space name used by `InfiniteView` and `ConversationList`.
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

enum InfiniteViewLayoutPhase {
    case establishingInsets
    case establishingPosition
    case stable
}

struct InfiniteViewScrollState {
    var edgeLock = false
    var suppressedScrollCallbacks = 0
    var pendingTopEdgeLoad = false
    var pendingAnimatedAction: InfiniteViewAction?
}

// MARK: - HostedScrollView
/// A `UIScrollView` that hosts SwiftUI content and provides scroll-edge detection,
/// offset compensation, and metric reporting.
///
/// Moved to file scope because nesting it inside `InfiniteView<Content>` makes all
/// delegate methods inherit the generic context, which prevents `@objc` conformance
/// required by `UIScrollViewDelegate`.
final class HostedScrollView: UIScrollView, UIScrollViewDelegate {
    private let host: UIHostingController<AnyView>

    var onApproachingEdge: (Edge, InfiniteViewScrollMetrics) async -> Void
    var onScrollMetricsChanged: (InfiniteViewScrollMetrics) -> Void = { _ in }

    private var scrollState = InfiniteViewScrollState()
    private var layoutPhase: InfiniteViewLayoutPhase = .establishingInsets

    init<HostedContent: View>(
        content: @escaping () -> HostedContent,
        onApproachingEdge: @escaping (Edge, InfiniteViewScrollMetrics) async -> Void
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

    // MARK: - Layout
    func updateView<HostedContent: View>(edgeInsets: EdgeInsets, content: () -> HostedContent) {
        host.rootView = AnyView(content())

        let previousBottomInset = contentInset.bottom
        let wasNearBottom = abs(maxContentOffsetY - contentOffset.y) < 2

        let (targetWidth, hostedHeight) = measureContentSize()
        let blankSpace = computeBlankSpace(height: hostedHeight, edgeInsets: edgeInsets)

        var uiInsets = edgeInsets.uiEdgeInsets
        uiInsets.top += blankSpace

        applyInsetsAndSize(uiInsets, width: targetWidth, height: hostedHeight)
        adjustOffsetForLayout(previousBottomInset: previousBottomInset, newBottomInset: uiInsets.bottom, wasNearBottom: wasNearBottom)

        if layoutPhase == .establishingInsets {
            layoutPhase = .establishingPosition
        }

        emitScrollMetrics()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        emitScrollMetrics()
    }

    // MARK: - UIScrollViewDelegate
    func scrollViewDidScroll(_: UIScrollView) {
        emitScrollMetrics()

        if scrollState.suppressedScrollCallbacks > 0 {
            scrollState.suppressedScrollCallbacks -= 1
            return
        }

        checkEdgeProximity()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === self else { return }
        if !decelerate {
            emitScrollMetrics()
            checkEdgeProximity()
            flushPendingAnimatedActionIfNeeded()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === self else { return }
        emitScrollMetrics()

        if scrollState.pendingTopEdgeLoad {
            scrollState.pendingTopEdgeLoad = false
            checkEdgeProximity()
            return
        }

        flushPendingAnimatedActionIfNeeded()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === self else { return }
        emitScrollMetrics()
        checkEdgeProximity()
        flushPendingAnimatedActionIfNeeded()
    }

    // MARK: - Positioning
    func scrollToTop(animated: Bool) {
        let action = InfiniteViewAction.top(animated: animated)

        guard !(animated && isUserScrollInProgress) else {
            scrollState.pendingAnimatedAction = action
            return
        }

        applyActionNow(action)
    }

    func scrollToBottom(animated: Bool) {
        let action = InfiniteViewAction.bottom(animated: animated)

        guard !(animated && isUserScrollInProgress) else {
            scrollState.pendingAnimatedAction = action
            return
        }

        applyActionNow(action)
    }

    func adjustContentOffset(by deltaY: CGFloat) {
        guard abs(deltaY) > 0.5 else { return }
        adjustContentOffsetNow(by: deltaY, emitMetrics: true)
    }

    // MARK: - Edge Detection
    private func checkEdgeProximity() {
        guard !scrollState.edgeLock else { return }

        let topVicinity: CGFloat = 100
        let bottomVicinity = max(bounds.height / 2, 200)

        let nearTop = isNearTop(within: topVicinity)
        let nearBottom = isNearBottom(within: bottomVicinity)

        if !nearTop {
            scrollState.pendingTopEdgeLoad = false
        }

        if nearTop {
            if isTracking || isDragging || isDecelerating {
                scrollState.pendingTopEdgeLoad = true
                return
            }

            scrollState.edgeLock = true
            let metrics = currentScrollMetrics()
            Task { @MainActor in
                await onApproachingEdge(.top, metrics)
                scrollState.edgeLock = false
            }
            return
        }

        if nearBottom {
            scrollState.edgeLock = true
            let metrics = currentScrollMetrics()
            Task { @MainActor in
                await onApproachingEdge(.bottom, metrics)
                scrollState.edgeLock = false
            }
        }
    }

    private func isNearTop(within offset: CGFloat) -> Bool {
        contentOffset.y + adjustedContentInset.top <= offset
    }

    private func isNearBottom(within offset: CGFloat) -> Bool {
        maxContentOffsetY - contentOffset.y <= offset
    }

    private var isNearBottom: Bool {
        maxContentOffsetY - contentOffset.y < 2
    }

    // MARK: - Metrics
    private var maxContentOffsetY: CGFloat {
        max(
            contentSize.height - bounds.height + adjustedContentInset.bottom,
            -adjustedContentInset.top
        )
    }

    private var pageHeight: CGFloat {
        bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
    }

    private var isUserScrollInProgress: Bool {
        isDragging || isDecelerating
    }

    private func emitScrollMetrics() {
        onScrollMetricsChanged(currentScrollMetrics())
    }

    private func currentScrollMetrics() -> InfiniteViewScrollMetrics {
        let visibleRect = CGRect(
            x: 0,
            y: contentOffset.y + adjustedContentInset.top,
            width: bounds.width,
            height: max(0, bounds.height - adjustedContentInset.top - adjustedContentInset.bottom)
        )

        return InfiniteViewScrollMetrics(
            visibleRect: visibleRect,
            contentSize: contentSize,
            contentInset: adjustedContentInset
        )
    }

    // MARK: - Internal Helpers
    private func measureContentSize() -> (width: CGFloat, height: CGFloat) {
        let targetWidth = max(bounds.width, 1)
        let targetSize = CGSize(
            width: targetWidth,
            height: UIView.layoutFittingCompressedSize.height
        )
        let measuredSize = host.sizeThatFits(in: targetSize)
        return (targetWidth, measuredSize.height)
    }

    private func computeBlankSpace(height: CGFloat, edgeInsets: EdgeInsets) -> CGFloat {
        max(0, pageHeight - height - edgeInsets.top - edgeInsets.bottom)
    }

    private func applyInsetsAndSize(_ insets: UIEdgeInsets, width: CGFloat, height: CGFloat) {
        contentInset = insets
        contentSize = CGSize(width: width, height: height)
        host.view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: height))
    }

    private func adjustOffsetForLayout(previousBottomInset: CGFloat, newBottomInset: CGFloat, wasNearBottom: Bool) {
        guard layoutPhase != .establishingInsets else { return }
        guard
            !isTracking,
            !isDragging,
            !isDecelerating,
            layer.animation(forKey: "position") == nil
        else { return }

        if wasNearBottom {
            setContentOffset(
                CGPoint(x: contentOffset.x, y: maxContentOffsetY),
                animated: false
            )
        } else {
            let delta = newBottomInset - previousBottomInset
            adjustContentOffsetNow(by: delta, emitMetrics: false)
        }
        
        layoutPhase = .stable
    }

    private func adjustContentOffsetNow(by deltaY: CGFloat, emitMetrics: Bool) {
        guard abs(deltaY) > 0.5 else { return }

        scrollState.suppressedScrollCallbacks = max(scrollState.suppressedScrollCallbacks, 2)

        var offset = contentOffset
        offset.y += deltaY
        setContentOffset(offset, animated: false)

        if emitMetrics {
            emitScrollMetrics()
        }
    }

    private func applyActionNow(_ action: InfiniteViewAction) {
        switch action {
        case .top(let animated):
            setContentOffset(
                CGPoint(x: contentOffset.x, y: -adjustedContentInset.top),
                animated: animated
            )

        case .bottom(let animated):
            setContentOffset(
                CGPoint(x: contentOffset.x, y: maxContentOffsetY),
                animated: animated
            )
        }

        layoutPhase = .stable

        if !action.isAnimated {
            emitScrollMetrics()
            checkEdgeProximity()
        }
    }

    private func flushPendingAnimatedActionIfNeeded() {
        guard !isUserScrollInProgress else { return }
        guard let pending = scrollState.pendingAnimatedAction else { return }

        scrollState.pendingAnimatedAction = nil
        applyActionNow(pending)
    }
}

// MARK: - UIViewRepresentable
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
    let onApproachingEdge: (Edge, InfiniteViewScrollMetrics) async -> Void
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
        scrollView.onApproachingEdge = onApproachingEdge
        scrollView.onScrollMetricsChanged = onScrollMetricsChanged
        scrollView.updateView(edgeInsets: edgeInsets, content: wrappedContent)

        consumeActionIfNew(scrollView, context: context)
        consumeCompensationIfNew(scrollView, context: context)
    }

    private func wrappedContent() -> some View {
        content()
            .coordinateSpace(name: infiniteViewContentCoordinateSpaceName)
    }

    // MARK: - Coordinator
    final class Coordinator {
        var lastAppliedAction: InfiniteViewAction?
        var lastAppliedCompensationID: UUID?
    }

    // MARK: - Action / Compensation Consumption
    private func consumeActionIfNew(_ scrollView: HostedScrollView, context: Context) {
        guard let action, context.coordinator.lastAppliedAction != action else { return }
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

    private func consumeCompensationIfNew(_ scrollView: HostedScrollView, context: Context) {
        guard let compensation, context.coordinator.lastAppliedCompensationID != compensation.id else { return }
        context.coordinator.lastAppliedCompensationID = compensation.id
        scrollView.adjustContentOffset(by: compensation.deltaY)

        DispatchQueue.main.async {
            self.compensation = nil
        }
    }
}

// MARK: - Helpers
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

private extension InfiniteViewAction {
    var isAnimated: Bool {
        switch self {
        case .top(let animated), .bottom(let animated):
            return animated
        }
    }
}
