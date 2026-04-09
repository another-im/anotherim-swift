import SwiftUI

let infiniteViewContentCoordinateSpaceName = "InfiniteViewContentCoordinateSpace"

enum InfiniteViewAction: Equatable {
    case top(animated: Bool)
    case bottom(animated: Bool)
}

struct InfiniteViewCompensation: Identifiable, Equatable {
    let id = UUID()
    let deltaY: CGFloat
}

struct InfiniteViewScrollMetrics: Equatable {
    let visibleRect: CGRect
    let contentSize: CGSize
    let contentInset: UIEdgeInsets
    let distanceFromTop: CGFloat
    let distanceFromBottom: CGFloat
    let isUserInteracting: Bool
}

private enum LayoutPhase {
    case establishingInsets
    case establishingPosition
    case stable
}

final class HostedScrollView: UIScrollView, UIScrollViewDelegate {
    private let host: UIHostingController<AnyView>

    var onMetricsChanged: (InfiniteViewScrollMetrics) -> Void = { _ in }

    private var layoutPhase: LayoutPhase = .establishingInsets
    private var deferredCompensationDeltaY: CGFloat = 0

    init<HostedContent: View>(content: @escaping () -> HostedContent) {
        host = UIHostingController(rootView: AnyView(content()))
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

    func updateView<HostedContent: View>(edgeInsets: EdgeInsets, content: () -> HostedContent) {
        let previousBottomInset = contentInset.bottom
        let wasNearBottom = abs(maxContentOffsetY - contentOffset.y) < 2

        UIView.performWithoutAnimation {
            host.rootView = AnyView(
                content()
                    .transaction { transaction in
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
            )
            host.view.layoutIfNeeded()
        }

        let size = measureContentSize()

        var insets = edgeInsets.uiEdgeInsets
        insets.top += max(0, pageHeight - size.height - edgeInsets.top - edgeInsets.bottom)

        UIView.performWithoutAnimation {
            contentInset = insets
            contentSize = size
            host.view.frame = CGRect(origin: .zero, size: size)

            if
                layoutPhase != .establishingInsets,
                !isTracking,
                !isDragging,
                !isDecelerating,
                !isProgrammaticAnimationInProgress
            {
                if wasNearBottom {
                    setContentOffset(CGPoint(x: contentOffset.x, y: maxContentOffsetY), animated: false)
                } else {
                    adjustContentOffsetNow(by: insets.bottom - previousBottomInset, shouldEmitMetrics: false)
                }
                layoutPhase = .stable
            }

            if layoutPhase == .establishingInsets {
                layoutPhase = .establishingPosition
            }
        }

        emitMetrics()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        emitMetrics()
    }

    func scrollViewDidScroll(_: UIScrollView) {
        emitMetrics()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === self else { return }
        emitMetrics()
        if !decelerate {
            flushDeferredCompensationIfNeeded()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === self else { return }
        emitMetrics()
        flushDeferredCompensationIfNeeded()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === self else { return }
        emitMetrics()
        flushDeferredCompensationIfNeeded()
    }

    func apply(_ action: InfiniteViewAction) {
        interruptScrolling()

        let targetY: CGFloat = switch action {
        case .top:
            -adjustedContentInset.top
        case .bottom:
            maxContentOffsetY
        }

        setContentOffset(CGPoint(x: contentOffset.x, y: targetY), animated: action.isAnimated)
        layoutPhase = .stable

        if !action.isAnimated {
            emitMetrics()
        }
    }

    func adjustContentOffset(by deltaY: CGFloat) {
        guard abs(deltaY) > 0.5 else { return }
        guard !isUserScrollInProgress else {
            deferredCompensationDeltaY += deltaY
            return
        }

        adjustContentOffsetNow(by: deltaY, shouldEmitMetrics: true)
    }

    private var maxContentOffsetY: CGFloat {
        max(contentSize.height - bounds.height + adjustedContentInset.bottom, -adjustedContentInset.top)
    }

    private var pageHeight: CGFloat {
        bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
    }

    private var isUserScrollInProgress: Bool {
        isTracking || isDragging || isDecelerating
    }

    private var isProgrammaticAnimationInProgress: Bool {
        layer.animationKeys()?.isEmpty == false
    }

    private func interruptScrolling() {
        deferredCompensationDeltaY = 0

        if isProgrammaticAnimationInProgress || isDecelerating {
            setContentOffset(contentOffset, animated: false)
        }
    }

    private func emitMetrics() {
        let visibleRect = CGRect(
            x: 0,
            y: contentOffset.y + adjustedContentInset.top,
            width: bounds.width,
            height: max(0, bounds.height - adjustedContentInset.top - adjustedContentInset.bottom)
        )

        onMetricsChanged(
            InfiniteViewScrollMetrics(
                visibleRect: visibleRect,
                contentSize: contentSize,
                contentInset: adjustedContentInset,
                distanceFromTop: max(0, visibleRect.minY),
                distanceFromBottom: max(0, contentSize.height - visibleRect.maxY),
                isUserInteracting: isUserScrollInProgress
            )
        )
    }

    private func measureContentSize() -> CGSize {
        let width = max(bounds.width, 1)
        let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let height = host.sizeThatFits(in: target).height
        return CGSize(width: width, height: height)
    }

    func adjustContentOffsetNow(by deltaY: CGFloat, shouldEmitMetrics: Bool) {
        guard abs(deltaY) > 0.5 else { return }

        setContentOffset(CGPoint(x: contentOffset.x, y: contentOffset.y + deltaY), animated: false)

        if shouldEmitMetrics {
            emitMetrics()
        }
    }

    private func flushDeferredCompensationIfNeeded() {
        guard !isUserScrollInProgress else { return }
        guard abs(deferredCompensationDeltaY) > 0.5 else { return }

        let deltaY = deferredCompensationDeltaY
        deferredCompensationDeltaY = 0
        adjustContentOffsetNow(by: deltaY, shouldEmitMetrics: true)
    }
}

struct InfiniteView<Content: View>: UIViewRepresentable {
    @Binding var action: InfiniteViewAction?
    @Binding var compensation: InfiniteViewCompensation?

    var edgeInsets: EdgeInsets = .zero
    let content: () -> Content
    let onMetricsChanged: (InfiniteViewScrollMetrics) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context _: Context) -> HostedScrollView {
        let scrollView = HostedScrollView(content: wrappedContent)
        scrollView.onMetricsChanged = onMetricsChanged
        return scrollView
    }

    func updateUIView(_ scrollView: HostedScrollView, context: Context) {
        scrollView.onMetricsChanged = onMetricsChanged

        let pendingCompensation: InfiniteViewCompensation? = {
            guard
                let compensation,
                context.coordinator.lastAppliedCompensationID != compensation.id
            else { return nil }

            context.coordinator.lastAppliedCompensationID = compensation.id
            return compensation
        }()

        UIView.performWithoutAnimation {
            if let pendingCompensation {
                scrollView.adjustContentOffsetNow(
                    by: pendingCompensation.deltaY,
                    shouldEmitMetrics: false
                )
            }

            scrollView.updateView(
                edgeInsets: edgeInsets,
                content: wrappedContent
            )
        }

        if let action, context.coordinator.lastAppliedAction != action {
            context.coordinator.lastAppliedAction = action
            scrollView.apply(action)

            DispatchQueue.main.async {
                self.action = nil
                context.coordinator.lastAppliedAction = nil
            }
        }

        if pendingCompensation != nil {
            DispatchQueue.main.async {
                self.compensation = nil
            }
        }
    }

    private func wrappedContent() -> some View {
        content()
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .coordinateSpace(name: infiniteViewContentCoordinateSpaceName)
    }

    final class Coordinator {
        var lastAppliedAction: InfiniteViewAction?
        var lastAppliedCompensationID: UUID?
    }
}

private extension EdgeInsets {
    var uiEdgeInsets: UIEdgeInsets {
        UIEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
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
