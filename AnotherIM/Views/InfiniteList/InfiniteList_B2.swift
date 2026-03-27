import SwiftUI

/// Rows only need stable identity.
///
/// The original version required a precomputed row height. That works only when
/// heights are fixed or cheaply predictable. Real chat rows are rarely like
/// that, so this version removes the height requirement entirely.
protocol InfiniteListItem: Identifiable {
    var id: String { get }
}

/// A chat-oriented infinite list built on top of `InfiniteView`.
///
/// This version preserves scroll position using a real *anchor row* instead of a
/// synthetic top spacer. The algorithm is:
///
/// 1. Detect that the user is approaching the top edge.
/// 2. Pick one visible row near the top of the viewport.
/// 3. Remember that row's `id` and `minY` in content coordinates.
/// 4. Ask the data source to prepend older rows.
/// 5. After layout updates, find the same row again.
/// 6. Shift the scroll offset by the exact delta needed to keep the row fixed.
struct InfiniteList<Content: View, Item: InfiniteListItem>: View {
    let items: [Item]
    var edgeInsets: EdgeInsets = .zero
    let onLoadMore: (Edge) async -> Bool

    @Binding var action: InfiniteViewAction?
    @ViewBuilder let cellContent: (Item) -> Content

    @State private var model = Model()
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
        .onChange(of: items.map(\.id)) { _, newIDs in
            model.noteVisibleIDs(newIDs)
            tryEmitCompensationIfNeeded()
        }
    }

    /// Build the actual rows.
    ///
    /// Every row reports its frame in the content coordinate space owned by
    /// `InfiniteView`. That gives us a live map: `itemID -> frame in content`.
    private func content() -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                cellContent(item)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RowFrameReader(id: item.id))
            }
        }
    }

    /// React to proximity to the top or bottom edge.
    ///
    /// Top-edge loading is special because we must first capture an anchor.
    private func handleApproachingEdge(_ edge: Edge) async {
        guard !model.isEndOfData(for: edge) else { return }

        if edge == .top {
            model.beginTopPrependPreservationIfPossible()
        }

        let reachedEnd = await onLoadMore(edge)
        model.setEndOfData(reachedEnd, for: edge)
    }

    /// Keep the current viewport metrics up to date.
    private func handleScrollMetricsChanged(_ metrics: InfiniteViewScrollMetrics) {
        model.scrollMetrics = metrics
    }

    /// Refresh the frame map whenever SwiftUI recomputes child geometry.
    ///
    /// We also aggressively drop stale frame entries here. Without cleanup,
    /// removed rows could leave behind outdated frames and become accidental
    /// anchor candidates later.
    private func handleRowFramesChanged(_ frames: [AnyHashable: CGRect]) {
        model.replaceFrames(with: frames)
        tryEmitCompensationIfNeeded()
    }

    /// If a prepend happened and the preserved anchor row has been measured again,
    /// emit exactly one scroll compensation request.
    private func tryEmitCompensationIfNeeded() {
        guard let deltaY = model.makeCompensationIfNeeded() else { return }
        compensation = InfiniteViewCompensation(deltaY: deltaY)
    }
}

// MARK: - Internal state

private extension InfiniteList {
    struct PendingAnchor: Equatable {
        let id: AnyHashable
        let minY: CGFloat
    }

    struct Model {
        var endOfData: [Edge: Bool] = [:]
        var itemFrames: [AnyHashable: CGRect] = [:]
        var scrollMetrics = InfiniteViewScrollMetrics(
            visibleRect: .zero,
            contentSize: .zero,
            contentInset: .zero
        )

        /// The row that should stay visually fixed during the current top prepend.
        var pendingAnchor: PendingAnchor?

        /// Snapshot of visible ids before the prepend request started.
        ///
        /// We use this to detect that the dataset truly changed, instead of trying
        /// to compensate on every random layout refresh.
        var idsBeforePrepend: [AnyHashable] = []

        /// Becomes true only after we observe that the list prefix changed.
        var didObserveTopPrepend = false

        mutating func setEndOfData(_ value: Bool, for edge: Edge) {
            endOfData[edge] = value
        }

        func isEndOfData(for edge: Edge) -> Bool {
            endOfData[edge] ?? false
        }

        mutating func replaceFrames(with frames: [AnyHashable: CGRect]) {
            itemFrames = frames
        }

        mutating func noteVisibleIDs(_ ids: [AnyHashable]) {
            guard !idsBeforePrepend.isEmpty else { return }
            didObserveTopPrepend = hasPrependedItems(oldIDs: idsBeforePrepend, newIDs: ids)
        }

        /// Start preserving the currently visible top anchor before requesting a
        /// prepend from the outside world.
        mutating func beginTopPrependPreservationIfPossible() {
            guard pendingAnchor == nil else { return }
            guard let anchor = currentVisibleTopAnchor() else { return }

            pendingAnchor = anchor
            idsBeforePrepend = visibleIDOrderGuess()
            didObserveTopPrepend = false
        }

        /// If a prepend was observed and the anchor row has a fresh frame, compute
        /// the exact compensation delta and clear the pending state.
        mutating func makeCompensationIfNeeded() -> CGFloat? {
            guard didObserveTopPrepend else { return nil }
            guard let pendingAnchor else { return nil }
            guard let newFrame = itemFrames[pendingAnchor.id] else { return nil }

            let deltaY = newFrame.minY - pendingAnchor.minY

            self.pendingAnchor = nil
            idsBeforePrepend = []
            didObserveTopPrepend = false

            return deltaY
        }

        /// Pick the visible row whose top edge is nearest to the viewport top.
        ///
        /// This usually matches the user's reading position best in a chat.
        func currentVisibleTopAnchor() -> PendingAnchor? {
            let visibleRect = scrollMetrics.visibleRect

            let visibleCandidates = itemFrames.compactMap { id, frame -> PendingAnchor? in
                guard frame.intersects(visibleRect) else { return nil }
                return PendingAnchor(id: id, minY: frame.minY)
            }

            if
                let bestVisible = visibleCandidates.min(by: { lhs, rhs in
                    abs(lhs.minY - visibleRect.minY) < abs(rhs.minY - visibleRect.minY)
                })
            // swiftlint:disable:next opening_brace
            {
                return bestVisible
            }

            // Fallback: if no intersecting frame exists yet, use the first row that
            // appears at or below the viewport top.
            let belowTopCandidates = itemFrames.compactMap { id, frame -> PendingAnchor? in
                guard frame.maxY >= visibleRect.minY else { return nil }
                return PendingAnchor(id: id, minY: frame.minY)
            }

            return belowTopCandidates.min(by: { $0.minY < $1.minY })
        }

        /// Build a best-effort top-to-bottom order from measured row frames.
        ///
        /// We do not rely on dictionary iteration order. Instead, we sort by the
        /// current `minY` so we can detect whether new rows appeared at the top.
        func visibleIDOrderGuess() -> [AnyHashable] {
            itemFrames
                .sorted { lhs, rhs in
                    if lhs.value.minY == rhs.value.minY {
                        return String(describing: lhs.key) < String(describing: rhs.key)
                    }
                    return lhs.value.minY < rhs.value.minY
                }
                .map(\.key)
        }

        /// Detect whether the new id order looks like a prepend of older rows.
        ///
        /// The key property of a prepend is that the old sequence should still
        /// exist as a suffix of the new sequence, while the new prefix contains
        /// extra rows.
        func hasPrependedItems(oldIDs: [AnyHashable], newIDs: [AnyHashable]) -> Bool {
            guard !oldIDs.isEmpty else { return false }
            guard newIDs.count > oldIDs.count else { return false }

            let suffix = Array(newIDs.suffix(oldIDs.count))
            return suffix == oldIDs
        }
    }
}

// MARK: - Geometry reporting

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
