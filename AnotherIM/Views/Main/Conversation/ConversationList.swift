import another_xmpp_swift
import SwiftUI

struct ConversationListViewport: Equatable {
    let isAtBottom: Bool
    let hasValidViewport: Bool
}

struct ConversationList<Content: View>: View {
    let conversationID: String?
    let items: [ConversationListItem]
    var edgeInsets: EdgeInsets = .zero
    let isLoadingHistory: Bool
    let canLoadPreviousPage: Bool
    let onLoadPreviousPage: () async -> Bool
    var onViewportChanged: ((ConversationListViewport) -> Void)?

    @Binding var action: InfiniteViewAction?
    @ViewBuilder let contentBuilder: (ConversationListItem) -> Content

    @State private var model = Model()
    @State private var compensation: InfiniteViewCompensation?

    var body: some View {
        InfiniteView(
            action: $action,
            compensation: $compensation,
            edgeInsets: edgeInsets,
            content: content,
            onMetricsChanged: handleMetricsChanged
        )
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .onPreferenceChange(RowFramePreferenceKey.self, perform: handleRowFramesChanged)
        .onAppear {
            updateModel {
                $0.canLoadPreviousPage = canLoadPreviousPage
                $0.isLoadingHistory = isLoadingHistory
            }
        }
        .onChange(of: conversationID) { _, _ in resetConversation() }
        .onChange(of: items.map(\.id)) { _, _ in
            updateModel { $0.pruneFrames(validIDs: Set(items.map(\.id))) }
        }
        .onChange(of: isLoadingHistory) { oldValue, newValue in
            updateModel { $0.updateLoadingState(from: oldValue, to: newValue) }
        }
        .onChange(of: canLoadPreviousPage) { _, newValue in
            updateModel { $0.canLoadPreviousPage = newValue }
        }
        .onChange(of: action) { _, newValue in
            guard case .bottom? = newValue else { return }
            model.resetPrepend()
            compensation = nil
        }
    }

    private func content() -> some View {
        VStack(spacing: 0) {
            if model.virtualTopSpacer > 0.5 {
                Color.clear
                    .frame(height: model.virtualTopSpacer)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }

            ForEach(items) { item in
                contentBuilder(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RowFrameReader(id: item.id))
                    .transition(.identity)
            }
        }
        .animation(nil, value: items.map(\.id))
        .animation(nil, value: model.virtualTopSpacer)
    }
}

private extension ConversationList {
    func resetConversation() {
        model.resetConversation()
        compensation = nil
        scheduleReconcile()
    }

    func updateModel(_ mutate: (inout Model) -> Void) {
        mutate(&model)
        scheduleReconcile()
    }

    func handleMetricsChanged(_ metrics: InfiniteViewScrollMetrics) {
        let snapshot = MetricsSnapshot(metrics: metrics)

        DispatchQueue.main.async {
            let shouldReconcile =
                self.model.metricsSnapshot != snapshot
                    || self.model.scrollMetrics != metrics

            guard shouldReconcile else { return }

            self.model.scrollMetrics = metrics
            self.model.metricsSnapshot = snapshot
            self.scheduleReconcile()
        }
    }

    func handleRowFramesChanged(_ frames: [String: CGRect]) {
        let validIDs = Set(items.map(\.id))
        guard model.mergeFrames(frames, validIDs: validIDs) else { return }
        scheduleReconcile()
    }

    func scheduleReconcile() {
        guard !model.isReconcileScheduled else { return }
        model.isReconcileScheduled = true
        DispatchQueue.main.async {
            self.model.isReconcileScheduled = false
            self.reconcile()
        }
    }

    func reconcile() {
        var deltaY: CGFloat = 0
        var transitioned = false
        var needsAnotherPass = false
        let isUserInteracting = model.scrollMetrics?.isUserInteracting ?? false

        model.isAtBottom = model.resolveBottomState()

        if model.didFinishLoadingThisTurn, !isUserInteracting {
            switch model.finishPrependIfPossible(items: items) {
            case .none:
                model.didFinishLoadingThisTurn = false

            case .waiting:
                needsAnotherPass = true

            case .awaitingLayout:
                model.didFinishLoadingThisTurn = false
                transitioned = true

            case .rollback(let rollback):
                model.didFinishLoadingThisTurn = false
                deltaY += rollback
                transitioned = true
            }
        }

        if !isUserInteracting, let resolved = model.resolvePrependIfPossible(items: items) {
            deltaY += resolved
            transitioned = true
        }

        let nearTop = model.isNearTop
        if
            !transitioned,
            nearTop,
            !model.wasNearTop,
            !isUserInteracting,
            let reserved = model.startPrependIfPossible(items: items)
        {
            deltaY += reserved
            transitioned = true
            Task {
                let didStart = await onLoadPreviousPage()
                DispatchQueue.main.async {
                    if !didStart, let rollback = self.model.cancelPrependIfPossible(items: self.items) {
                        self.emitCompensation(rollback)
                    }
                    self.scheduleReconcile()
                }
            }
        }

        if !isUserInteracting {
            model.wasNearTop = nearTop
        }

        emitCompensation(deltaY)
        emitViewportIfNeeded()

        if needsAnotherPass {
            DispatchQueue.main.async { self.scheduleReconcile() }
        }
    }

    func emitCompensation(_ deltaY: CGFloat) {
        guard abs(deltaY) > 0.5 else { return }
        compensation = InfiniteViewCompensation(deltaY: deltaY)
    }

    func emitViewportIfNeeded() {
        let viewport = ConversationListViewport(
            isAtBottom: model.isAtBottom,
            hasValidViewport: model.hasValidViewport
        )
        guard model.lastViewport != viewport else { return }
        model.lastViewport = viewport
        onViewportChanged?(viewport)
    }
}

private enum BottomStickiness {
    static let enter: CGFloat = 12
    static let exit: CGFloat = 60
}

private extension ConversationList {
    enum FinishOutcome {
        case none
        case waiting
        case awaitingLayout
        case rollback(CGFloat)
    }

    struct AnchorCandidate {
        let anchor: MessageAnchor
        let minY: CGFloat
        let visibleRatio: CGFloat
        let maxY: CGFloat
    }

    struct MetricsSnapshot: Equatable {
        let hasValidViewport: Bool
        let isUserInteracting: Bool
        let nearTop: Bool
        let bottomBand: Int
        let visibleHeight: Int

        init(metrics: InfiniteViewScrollMetrics) {
            let hasValidViewport = metrics.contentSize.height > 0 && metrics.visibleRect.height > 0
            self.hasValidViewport = hasValidViewport
            isUserInteracting = metrics.isUserInteracting
            nearTop = metrics.distanceFromTop <= max(metrics.visibleRect.height * 0.75, 240)
            bottomBand = Int((metrics.distanceFromBottom / 24).rounded(.down))
            visibleHeight = Int(metrics.visibleRect.height.rounded())
        }
    }

    struct PrependTransaction {
        enum Phase {
            case loading(waitTurnsRemaining: Int)
            case awaitingLayout
        }

        let keptAnchor: MessageAnchor
        let keptAnchorMinY: CGFloat
        let headAnchorBeforePrepend: MessageAnchor?
        let itemCountBeforePrepend: Int
        let reservedHeight: CGFloat
        var phase: Phase
    }

    struct Model {
        var itemFrames: [String: CGRect] = [:]
        var scrollMetrics: InfiniteViewScrollMetrics?
        var metricsSnapshot: MetricsSnapshot?
        var isLoadingHistory = false
        var canLoadPreviousPage = false
        var isAtBottom = true
        var wasNearTop = false
        var virtualTopSpacer: CGFloat = 0
        var lastResolvedPrependHeight: CGFloat?
        var prepend: PrependTransaction?
        var didFinishLoadingThisTurn = false
        var isReconcileScheduled = false
        var lastViewport: ConversationListViewport?

        mutating func resetConversation() {
            itemFrames.removeAll()
            scrollMetrics = nil
            metricsSnapshot = nil
            isLoadingHistory = false
            canLoadPreviousPage = false
            isAtBottom = true
            wasNearTop = false
            virtualTopSpacer = 0
            lastResolvedPrependHeight = nil
            prepend = nil
            didFinishLoadingThisTurn = false
            isReconcileScheduled = false
            lastViewport = nil
        }

        mutating func resetPrepend() {
            prepend = nil
            virtualTopSpacer = 0
            wasNearTop = false
        }

        mutating func updateLoadingState(from oldValue: Bool, to newValue: Bool) {
            isLoadingHistory = newValue
            didFinishLoadingThisTurn = oldValue && !newValue
        }

        mutating func mergeFrames(_ frames: [String: CGRect], validIDs: Set<String>) -> Bool {
            var changed = false
            for (id, frame) in frames where validIDs.contains(id) {
                if itemFrames[id] != frame {
                    itemFrames[id] = frame
                    changed = true
                }
            }

            let previousCount = itemFrames.count
            itemFrames = itemFrames.filter { validIDs.contains($0.key) }
            return changed || previousCount != itemFrames.count
        }

        mutating func pruneFrames(validIDs: Set<String>) {
            itemFrames = itemFrames.filter { validIDs.contains($0.key) }
        }

        var hasValidViewport: Bool {
            guard let metrics = scrollMetrics else { return false }
            return metrics.contentSize.height > 0 && metrics.visibleRect.height > 0
        }

        var isNearTop: Bool {
            guard let metrics = scrollMetrics else { return false }
            return metrics.distanceFromTop <= max(metrics.visibleRect.height * 0.75, 240)
        }

        func resolveBottomState() -> Bool {
            guard let metrics = scrollMetrics else { return isAtBottom }
            let threshold = isAtBottom ? BottomStickiness.exit : BottomStickiness.enter
            return metrics.distanceFromBottom <= threshold
        }

        mutating func startPrependIfPossible(items: [ConversationListItem]) -> CGFloat? {
            guard
                hasValidViewport,
                !isLoadingHistory,
                canLoadPreviousPage,
                prepend == nil,
                let metrics = scrollMetrics,
                !metrics.isUserInteracting,
                let anchor = currentVisibleMessageAnchor(items: items, scrollMetrics: metrics)
            else { return nil }

            let reservedHeight = predictedReservedHeight(for: metrics)
            virtualTopSpacer = reservedHeight
            prepend = PrependTransaction(
                keptAnchor: anchor.anchor,
                keptAnchorMinY: anchor.minY,
                headAnchorBeforePrepend: currentHeadAnchor(in: items),
                itemCountBeforePrepend: items.count,
                reservedHeight: reservedHeight,
                phase: .loading(waitTurnsRemaining: 2)
            )
            return reservedHeight
        }

        mutating func finishPrependIfPossible(items: [ConversationListItem]) -> FinishOutcome {
            guard
                let metrics = scrollMetrics,
                !metrics.isUserInteracting,
                var prepend,
                case .loading(let waitTurnsRemaining) = prepend.phase
            else { return .none }

            if items.count <= prepend.itemCountBeforePrepend, waitTurnsRemaining > 0 {
                prepend.phase = .loading(waitTurnsRemaining: waitTurnsRemaining - 1)
                self.prepend = prepend
                return .waiting
            }

            guard currentHeadAnchor(in: items) != prepend.headAnchorBeforePrepend else {
                let rollback = -virtualTopSpacer
                virtualTopSpacer = 0
                self.prepend = nil
                return .rollback(rollback)
            }

            prepend.phase = .awaitingLayout
            self.prepend = prepend
            return .awaitingLayout
        }

        mutating func cancelPrependIfPossible(items: [ConversationListItem]) -> CGFloat? {
            guard
                let metrics = scrollMetrics,
                !metrics.isUserInteracting,
                prepend != nil,
                currentVisibleMessageAnchor(items: items, scrollMetrics: metrics) != nil
            else { return nil }

            let rollback = -virtualTopSpacer
            virtualTopSpacer = 0
            prepend = nil
            return rollback
        }

        mutating func resolvePrependIfPossible(items: [ConversationListItem]) -> CGFloat? {
            guard
                let metrics = scrollMetrics,
                !metrics.isUserInteracting,
                let prepend,
                case .awaitingLayout = prepend.phase,
                let keptItem = items.first(where: { $0.messageAnchor == prepend.keptAnchor }),
                let frame = itemFrames[keptItem.id]
            else { return nil }

            let measuredShiftWithSpacer = frame.minY - prepend.keptAnchorMinY
            guard measuredShiftWithSpacer > 0.5 else { return nil }

            let actualInsertedHeight = measuredShiftWithSpacer - prepend.reservedHeight
            let additionalCompensation = actualInsertedHeight - prepend.reservedHeight

            virtualTopSpacer = 0
            self.prepend = nil
            lastResolvedPrependHeight = actualInsertedHeight

            return additionalCompensation
        }

        func currentVisibleMessageAnchor(
            items: [ConversationListItem],
            scrollMetrics: InfiniteViewScrollMetrics
        ) -> AnchorCandidate? {
            let visibleRect = scrollMetrics.visibleRect
            let safeTopBand = visibleRect.minY + 16
            let candidates = items.compactMap { item -> AnchorCandidate? in
                guard
                    case .message(_, let anchor) = item,
                    let frame = itemFrames[item.id]
                else { return nil }

                let intersection = frame.intersection(visibleRect)
                guard !intersection.isNull, intersection.height > 0 else { return nil }

                return AnchorCandidate(
                    anchor: anchor,
                    minY: frame.minY,
                    visibleRatio: intersection.height / max(frame.height, 1),
                    maxY: frame.maxY
                )
            }

            let preferred = candidates.filter {
                $0.maxY > safeTopBand && $0.visibleRatio >= 0.55
            }

            return preferred.min(by: { $0.minY < $1.minY })
                ?? candidates.max(by: {
                    $0.visibleRatio == $1.visibleRatio ? $0.minY > $1.minY : $0.visibleRatio < $1.visibleRatio
                })
        }

        func currentHeadAnchor(in items: [ConversationListItem]) -> MessageAnchor? {
            items.lazy.compactMap(\.messageAnchor).first
        }

        func predictedReservedHeight(for metrics: InfiniteViewScrollMetrics) -> CGFloat {
            let fallbackHeight = max(metrics.visibleRect.height, 1) * 0.9
            return max(lastResolvedPrependHeight ?? fallbackHeight, 240)
        }
    }
}

private struct RowFrameReader: View {
    let id: String

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: RowFramePreferenceKey.self,
                value: [id: proxy.frame(in: .named(infiniteViewContentCoordinateSpaceName))]
            )
        }
    }
}

private struct RowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newValue in newValue })
    }
}
