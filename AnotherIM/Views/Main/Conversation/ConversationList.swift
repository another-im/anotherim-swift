import another_xmpp_swift
import SwiftUI

// MARK: - View
struct ConversationList<Content: View>: View {
    let items: [ConversationListItem]
    var edgeInsets: EdgeInsets = .zero
    let onLoadMore: (Edge) async -> Bool
    var onScrollMetricsChanged: ((InfiniteViewScrollMetrics) -> Void)?
    var onIsAtBottomChanged: ((Bool) -> Void)?
    let anchorForItem: ((ConversationListItem) -> MessageAnchor?)?

    @Binding var action: InfiniteViewAction?
    @ViewBuilder let contentBuilder: (ConversationListItem) -> Content

    @State private var anchorModel = AnchorModel()
    @State private var compensation: InfiniteViewCompensation?

    var body: some View {
        InfiniteView(
            action: $action,
            compensation: $compensation,
            edgeInsets: edgeInsets,
            content: content,
            onApproachingEdge: handleApproachingEdge,
            onScrollMetricsChanged: handleScrollMetricsChanged
        )
        .onPreferenceChange(RowFramePreferenceKey.self, perform: handleRowFramesChanged)
        .onChange(of: items.map(\.id)) { _, _ in
            tryEmitCompensationIfNeeded()
        }
    }

    private func content() -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                contentBuilder(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RowFrameReader(id: item.id))
            }
        }
    }
}

// MARK: - Scroll Handling
private extension ConversationList {
    func handleApproachingEdge(_ edge: Edge, scrollMetrics: InfiniteViewScrollMetrics) async {
        guard edge == .top else { return }

        anchorModel.startTopPrependIfPossible(
            items: items,
            scrollMetrics: scrollMetrics,
            anchorForItem: anchorForItem
        )

        let didStartLoad = await onLoadMore(edge)
        if !didStartLoad {
            anchorModel.cancelTopPrepend()
        }
    }

    func handleScrollMetricsChanged(_ metrics: InfiniteViewScrollMetrics) {
        let distanceFromBottom = metrics.contentSize.height - metrics.visibleRect.maxY
        let newIsAtBottom = distanceFromBottom < 100

        if anchorModel.scrollMetrics == metrics {
            onScrollMetricsChanged?(metrics)
            onIsAtBottomChanged?(newIsAtBottom)
            return
        }

        DispatchQueue.main.async {
            self.anchorModel.scrollMetrics = metrics
            onScrollMetricsChanged?(metrics)
            onIsAtBottomChanged?(newIsAtBottom)
        }
    }
}

// MARK: - Frame Tracking
private extension ConversationList {
    func handleRowFramesChanged(_ frames: [AnyHashable: CGRect]) {
        anchorModel.mergeFrames(frames, validIDs: Set(items.map(\.id)))
        tryEmitCompensationIfNeeded()
    }
}

// MARK: - Compensation
private extension ConversationList {
    func tryEmitCompensationIfNeeded() {
        guard
            let deltaY = anchorModel.resolveTopPrependIfPossible(
                items: items,
                anchorForItem: anchorForItem
            )
        else {
            return
        }

        if abs(deltaY) > 0.5 {
            compensation = InfiniteViewCompensation(deltaY: deltaY)
        }
    }
}

// MARK: - Anchor Preservation
private extension ConversationList {
    struct AnchorPreservationState: Equatable {
        let keptAnchor: MessageAnchor
        let keptAnchorMinY: CGFloat
        let headAnchorBeforePrepend: MessageAnchor?
    }

    struct AnchorCandidate: Equatable {
        let messageAnchor: MessageAnchor
        let minY: CGFloat
    }

    struct AnchorModel {
        var itemFrames: [AnyHashable: CGRect] = [:]
        var scrollMetrics = InfiniteViewScrollMetrics(
            visibleRect: .zero,
            contentSize: .zero,
            contentInset: .zero
        )

        var pendingTopPrepend: AnchorPreservationState?

        mutating func mergeFrames(
            _ frames: [AnyHashable: CGRect],
            validIDs: Set<AnyHashable>
        ) {
            itemFrames.merge(frames, uniquingKeysWith: { _, new in new })
            itemFrames = itemFrames.filter { validIDs.contains($0.key) }
        }

        mutating func startTopPrependIfPossible(
            items: [ConversationListItem],
            scrollMetrics: InfiniteViewScrollMetrics,
            anchorForItem: ((ConversationListItem) -> MessageAnchor?)?
        ) {
            guard pendingTopPrepend == nil else { return }
            guard let anchorForItem else { return }

            guard
                let visibleAnchor = currentVisibleTopAnchorToPreserve(
                    items: items,
                    scrollMetrics: scrollMetrics,
                    anchorForItem: anchorForItem
                )
            else {
                return
            }

            let currentHeadAnchor = items.lazy.compactMap(anchorForItem).first

            pendingTopPrepend = AnchorPreservationState(
                keptAnchor: visibleAnchor.messageAnchor,
                keptAnchorMinY: visibleAnchor.minY,
                headAnchorBeforePrepend: currentHeadAnchor
            )
        }

        mutating func cancelTopPrepend() {
            pendingTopPrepend = nil
        }

        mutating func resolveTopPrependIfPossible(
            items: [ConversationListItem],
            anchorForItem: ((ConversationListItem) -> MessageAnchor?)?
        ) -> CGFloat? {
            guard let pendingTopPrepend else { return nil }
            guard let anchorForItem else { return nil }

            let currentHeadAnchor = items.lazy.compactMap(anchorForItem).first

            guard currentHeadAnchor != pendingTopPrepend.headAnchorBeforePrepend else {
                return nil
            }

            guard
                let keptItem = items.first(where: { item in
                    anchorForItem(item) == pendingTopPrepend.keptAnchor
                })
            else {
                self.pendingTopPrepend = nil
                return 0
            }

            guard let newFrame = itemFrames[AnyHashable(keptItem.id)] else {
                return nil
            }

            let deltaY = newFrame.minY - pendingTopPrepend.keptAnchorMinY
            self.pendingTopPrepend = nil
            return deltaY
        }

        func currentVisibleTopAnchorToPreserve(
            items: [ConversationListItem],
            scrollMetrics: InfiniteViewScrollMetrics,
            anchorForItem: (ConversationListItem) -> MessageAnchor?
        ) -> AnchorCandidate? {
            let visibleRect = scrollMetrics.visibleRect
            let topThreshold = visibleRect.minY + 12

            let visibleCandidates = items.compactMap { item -> AnchorCandidate? in
                guard let messageAnchor = anchorForItem(item) else { return nil }
                guard let frame = itemFrames[AnyHashable(item.id)] else { return nil }
                guard frame.maxY > topThreshold else { return nil }
                guard frame.minY < visibleRect.maxY else { return nil }

                return AnchorCandidate(
                    messageAnchor: messageAnchor,
                    minY: frame.minY
                )
            }

            if let bestVisible = visibleCandidates.min(by: { $0.minY < $1.minY }) {
                return bestVisible
            }

            let belowTopCandidates = items.compactMap { item -> AnchorCandidate? in
                guard let messageAnchor = anchorForItem(item) else { return nil }
                guard let frame = itemFrames[AnyHashable(item.id)] else { return nil }
                guard frame.maxY >= visibleRect.minY else { return nil }

                return AnchorCandidate(
                    messageAnchor: messageAnchor,
                    minY: frame.minY
                )
            }

            return belowTopCandidates.min(by: { $0.minY < $1.minY })
        }
    }
}

// MARK: - Helpers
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
