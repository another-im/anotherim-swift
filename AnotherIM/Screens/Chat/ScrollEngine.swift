import ChatLayout
import DifferenceKit
import SwiftUI
import UIKit

struct ScrollEngineListConfiguration: Equatable {
    var additionalInsets: UIEdgeInsets = .zero
    var interItemSpacing: CGFloat = 0
    var interSectionSpacing: CGFloat = 0
    var keepContentAtBottomOfVisibleArea = true
    var keepContentOffsetAtBottomOnBatchUpdates = true
    var processOnlyVisibleItemsOnAnimatedBatchUpdates = true
    var estimatedItemSize = CGSize(width: 250, height: 44)
}

enum ScrollEngineScrollPosition: Equatable {
    case top
    case center
    case bottom
}

enum ScrollEngineScrollCommand<ItemID: Hashable>: Equatable {
    case none
    case scrollToBottom(animated: Bool)
    case scrollToItem(id: ItemID, position: ScrollEngineScrollPosition, animated: Bool)
}

protocol ScrollEngineItemAlignment {
    var alignment: ChatItemAlignment { get }
}

struct ScrollEngineDataUpdatePolicy: Equatable {
    let didPrependAtTop: Bool
    let shouldStickToBottom: Bool
    let shouldKeepPosition: Bool

    static func resolve<ItemID: Equatable>(
        sourceIDs: [ItemID],
        targetIDs: [ItemID],
        wasAtBottom: Bool,
        isUserScrolling: Bool
    ) -> ScrollEngineDataUpdatePolicy {
        let didGrow = targetIDs.count > sourceIDs.count
        let sameFirstID = targetIDs.first == sourceIDs.first
        let didPrependAtTop = didGrow && !sameFirstID
        let didGrowAwayFromTop = didGrow && sameFirstID
        let shouldStickToBottom = didGrowAwayFromTop && wasAtBottom && !isUserScrolling

        return ScrollEngineDataUpdatePolicy(
            didPrependAtTop: didPrependAtTop,
            shouldStickToBottom: shouldStickToBottom,
            shouldKeepPosition: !shouldStickToBottom && !isUserScrolling
        )
    }
}

enum ScrollEngineContentUpdate {
    static func changedIDs<ItemID: Hashable>(
        source: [ItemID: UInt64],
        target: [ItemID: UInt64],
        itemIDs: [ItemID]
    ) -> Set<ItemID> {
        Set(itemIDs.filter { source[$0, default: 0] != target[$0, default: 0] })
    }
}

@MainActor final class ScrollEngineController: UIViewController {
    let layout = CollectionViewChatLayout()
    lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    var willTransitionBlock: (() -> Void)?
    var didTransitionBlock: (() -> Void)?

    var willViewportHeightChangeBlock: (() -> Void)?
    var didViewportHeightChangeBlock: (() -> Void)?
    /// The list is another width than at its last layout: its first real
    /// one (a controller not yet in a window is laid out at a stock size),
    /// a rotation, a resized window.
    var didViewportWidthChangeBlock: (() -> Void)?

    private var lastBoundsHeight: CGFloat = 0
    private var lastBoundsWidth: CGFloat = 0
    private var isHandlingViewportHeightChange = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(collectionView)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let newHeight = view.bounds.height

        guard lastBoundsHeight > 0 else { return }
        guard lastBoundsHeight != newHeight else { return }
        guard transitionCoordinator == nil else { return }
        guard !isHandlingViewportHeightChange else { return }

        isHandlingViewportHeightChange = true
        willViewportHeightChangeBlock?()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let newWidth = view.bounds.width
        if lastBoundsWidth != newWidth {
            lastBoundsWidth = newWidth
            didViewportWidthChangeBlock?()
        }

        defer { lastBoundsHeight = view.bounds.height }
        guard isHandlingViewportHeightChange else { return }

        isHandlingViewportHeightChange = false
        didViewportHeightChangeBlock?()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        willTransitionBlock?()
        coordinator.animate(
            alongsideTransition: { _ in
                self.collectionView.performBatchUpdates(nil)
            },
            completion: { _ in
                self.didTransitionBlock?()
            }
        )
        super.viewWillTransition(to: size, with: coordinator)
    }
}

@MainActor struct ScrollEngineListView<Item: Identifiable & Equatable & ScrollEngineItemAlignment & Sendable, CellContent: View>: UIViewControllerRepresentable where Item.ID: Hashable {
    // required
    var items: [Item]
    var cellContent: (Item) -> CellContent

    // optional
    var contentVersions: [Item.ID: UInt64] = [:]
    var isLoadingOlder: Bool = false
    var contentInsets: UIEdgeInsets = .zero
    var scrollCommand: ScrollEngineScrollCommand<Item.ID> = .none
    var scrollCommandToken: UInt64 = 0
    var configuration: ScrollEngineListConfiguration = .init()
    var onReachedTop: () -> Void = {}
    var onIsAtBottomChanged: (Bool) -> Void = { _ in }
    var onVisibleItemsChanged: (Item.ID?, Item.ID?) -> Void = { _, _ in }

    func makeCoordinator() -> ScrollEngineCoordinator<Item, CellContent> {
        .init(parent: self)
    }

    func makeUIViewController(context: Context) -> ScrollEngineController {
        let controller = ScrollEngineController()
        context.coordinator.attach(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: ScrollEngineController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(controller: controller)
    }
}

private struct ScrollEngineDiffItem<Base: Identifiable & Equatable>: Differentiable, @unchecked Sendable where Base.ID: Hashable {
    let base: Base

    var differenceIdentifier: Base.ID {
        base.id
    }

    func isContentEqual(to source: ScrollEngineDiffItem<Base>) -> Bool {
        base == source.base
    }
}

@MainActor final class ScrollEngineCoordinator<Item: Identifiable & Equatable & ScrollEngineItemAlignment & Sendable, CellContent: View>: NSObject, UICollectionViewDelegate, UICollectionViewDataSource {
    typealias Props = ScrollEngineListView<Item, CellContent>

    var parent: Props

    private weak var controller: ScrollEngineController?
    private var renderedItems: [Item] = []
    private var renderedContentVersions: [Item.ID: UInt64] = [:]
    private var pendingParent: Props?
    private var pendingInsetSnapshot: ChatLayoutPositionSnapshot?
    private var pendingSizeSnapshot: ChatLayoutPositionSnapshot?
    private var lastAppliedScrollCommandToken: UInt64 = 0
    private var isApplyingUpdate = false
    private var isChangingSize = false
    /// The list's width when the rows were last measured (`reloadData`),
    /// and whether a width since then waits for a quiet moment. ChatLayout
    /// keeps a row's size from its first measurement, so a list measured
    /// at one width and shown at another (the first layout most of all)
    /// reads its rows again.
    private var renderedWidth: CGFloat = 0
    private var pendingWidthRemeasure = false
    private var isInterruptingScroll = false
    private var isScrollingToTop = false
    private var hasTriggeredTopLoad = false
    private var pendingViewportState: (isAtBottom: Bool, topID: Item.ID?, bottomID: Item.ID?)?
    private var isViewportPublicationScheduled = false

    private let reuseIdentifier = "ChatLayoutListHostingCell"

    private var isBusy: Bool {
        isApplyingUpdate
            || isChangingSize
            || isInterruptingScroll
            || isScrollingToTop
            || controller?.collectionView.isScrollAnimating == true
    }

    init(parent: Props) {
        self.parent = parent
    }

    // MARK: - UIKit protocols conformance
    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        renderedItems.count
    }

    func numberOfSections(in _: UICollectionView) -> Int {
        1
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        // swiftlint:disable:next force_cast
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: reuseIdentifier, for: indexPath) as! ScrollEngineHostingCell
        cell.collectionView = collectionView

        guard let item = renderedItems[safe: indexPath.item] else {
            assertionFailure("cellForItem out of bounds: \(indexPath.item) / \(renderedItems.count)")
            cell.contentConfiguration = nil
            return cell
        }

        configure(cell, with: item)
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        publishViewportSignals(scrollView)

        guard !parent.isLoadingOlder, !isBusy, !isScrollingToTop else { return }

        if isInTopTriggerZone(scrollView) {
            guard !hasTriggeredTopLoad else { return }
            hasTriggeredTopLoad = true
            parent.onReachedTop()
            return
        }

        hasTriggeredTopLoad = false
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard !isInterruptingScroll, !scrollView.isScrollAnimating else { return }
        isScrollingToTop = false
        publishViewportSignals(scrollView)
        drainPendingUpdate()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if decelerate {
            guard pendingParentHasNewScrollCommand else { return }
            drainPendingUpdate()
            return
        }

        publishViewportSignals(scrollView)
        drainPendingUpdate()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard !isInterruptingScroll, !scrollView.isScrollAnimating else { return }
        publishViewportSignals(scrollView)
        drainPendingUpdate()
    }

    func scrollViewShouldScrollToTop(_: UIScrollView) -> Bool {
        guard !isBusy else { return false }
        isScrollingToTop = true
        return true
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        isScrollingToTop = false
        hasTriggeredTopLoad = true
        publishViewportSignals(scrollView)
        guard !parent.isLoadingOlder else { return }
        parent.onReachedTop()
    }

    func scrollViewDidChangeAdjustedContentInset(_: UIScrollView) {
        guard let controller, let pendingInsetSnapshot, !isUserInitiatedScrolling(controller) else { return }
        self.pendingInsetSnapshot = nil
        controller.layout.restoreContentOffset(with: pendingInsetSnapshot)
        publishViewportSignals(controller.collectionView)
    }
}

extension ScrollEngineCoordinator: ChatLayoutDelegate {
    func sizeForItem(_: CollectionViewChatLayout, at _: IndexPath) -> ItemSize {
        .estimated(parent.configuration.estimatedItemSize)
    }

    func alignmentForItem(_: CollectionViewChatLayout, at indexPath: IndexPath) -> ChatItemAlignment {
        renderedItems[safe: indexPath.item]?.alignment ?? .fullWidth
    }
}

private extension ScrollEngineCoordinator {
    func attach(to controller: ScrollEngineController) {
        self.controller = controller

        // controller.collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: reuseIdentifier)
        controller.collectionView.register(
            ScrollEngineHostingCell.self,
            forCellWithReuseIdentifier: reuseIdentifier
        )

        controller.collectionView.dataSource = self
        controller.collectionView.delegate = self
        controller.collectionView.alwaysBounceVertical = true
        controller.collectionView.keyboardDismissMode = .interactive
        controller.collectionView.backgroundColor = .clear
        controller.collectionView.showsHorizontalScrollIndicator = false
        controller.collectionView.isPrefetchingEnabled = false
        controller.collectionView.automaticallyAdjustsScrollIndicatorInsets = true
        controller.layout.delegate = self

        controller.willTransitionBlock = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.isChangingSize = true
            self.pendingSizeSnapshot = self.stableSnapshot(for: controller)
            controller.collectionView.collectionViewLayout.invalidateLayout()
            controller.collectionView.setNeedsLayout()
        }

        controller.didTransitionBlock = { [weak self, weak controller] in
            guard let self, let controller else { return }

            if let pendingSizeSnapshot = self.pendingSizeSnapshot, !self.isUserInitiatedScrolling(controller) {
                controller.layout.restoreContentOffset(with: pendingSizeSnapshot)
            }

            self.pendingSizeSnapshot = nil
            self.isChangingSize = false
            controller.collectionView.collectionViewLayout.invalidateLayout()
            self.drainPendingUpdate()
            self.publishViewportSignals(controller.collectionView)
        }

        controller.willViewportHeightChangeBlock = { [weak self, weak controller] in
            guard let self, let controller else { return }
            guard !self.isBusy else { return }
            guard !self.isUserInitiatedScrolling(controller) else { return }
            self.isChangingSize = true
            self.pendingSizeSnapshot = controller.layout.getContentOffsetSnapshot(from: .bottom)
        }

        controller.didViewportHeightChangeBlock = { [weak self, weak controller] in
            guard let self, let controller else { return }
            guard self.isChangingSize else { return }

            if let pendingSizeSnapshot = self.pendingSizeSnapshot {
                controller.layout.restoreContentOffset(with: pendingSizeSnapshot)
            }

            self.pendingSizeSnapshot = nil
            self.isChangingSize = false
            self.drainPendingUpdate()
            self.publishViewportSignals(controller.collectionView)
        }

        controller.didViewportWidthChangeBlock = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.remeasureIfWidthChanged(controller)
        }
    }

    /// Rows measured at another width than the list has now are read
    /// again, in place: a row's text wraps at the list's width, and
    /// ChatLayout takes a height only from a reload.
    func remeasureIfWidthChanged(_ controller: ScrollEngineController) {
        guard !renderedItems.isEmpty, controller.collectionView.bounds.width != renderedWidth else { return }
        guard !isApplyingUpdate, !isChangingSize else {
            pendingWidthRemeasure = true
            return
        }
        pendingWidthRemeasure = false
        reloadAll(controller)
    }

    func update(controller: ScrollEngineController) {
        applyConfiguration(to: controller)
        applyInsetsIfNeeded(to: controller)
        refreshVisibleContentIfNeeded(to: controller)

        if hasNewScrollCommand {
            guard !isApplyingUpdate, !isChangingSize, !isUserInteracting(controller) else {
                pendingParent = parent
                return
            }

            // The current parent is newer than anything queued while the list was moving.
            pendingParent = nil
            interruptActiveScrolling(controller.collectionView)

            if applyDataUpdateIfNeeded(to: controller) {
                pendingParent = parent
                return
            }

            if applyScrollCommandIfNeeded(to: controller) { return }
        }

        guard !isBusy, !isUserInitiatedScrolling(controller) else {
            pendingParent = parent
            return
        }

        if applyDataUpdateIfNeeded(to: controller) {
            pendingParent = parent
            return
        }

        if applyScrollCommandIfNeeded(to: controller) { return }
        publishViewportSignals(controller.collectionView)
    }
}

private extension ScrollEngineCoordinator {
    func configure(_ cell: ScrollEngineHostingCell, with item: Item) {
        cell.contentConfiguration = UIHostingConfiguration {
            parent.cellContent(item)
        }
        .margins(.all, 0)
    }

    func refreshVisibleContentIfNeeded(to controller: ScrollEngineController) {
        guard !isApplyingUpdate, !isChangingSize else { return }
        guard parent.items == renderedItems else { return }

        let changedIDs = ScrollEngineContentUpdate.changedIDs(
            source: renderedContentVersions,
            target: parent.contentVersions,
            itemIDs: renderedItems.map(\.id)
        )
        guard !changedIDs.isEmpty else { return }

        let indexPaths = renderedItems.indices.compactMap { index -> IndexPath? in
            guard changedIDs.contains(renderedItems[index].id) else { return nil }
            return IndexPath(item: index, section: 0)
        }
        guard !indexPaths.isEmpty else { return }

        controller.layout.reconfigureItems(at: indexPaths)
        UIView.performWithoutAnimation {
            controller.collectionView.reconfigureItems(at: indexPaths)
        }
        renderedContentVersions = parent.contentVersions
    }
}

private extension ScrollEngineCoordinator {
    func applyConfiguration(to controller: ScrollEngineController) {
        let settings = controller.layout.settings
        let configuration = parent.configuration

        if settings.additionalInsets != configuration.additionalInsets {
            controller.layout.settings.additionalInsets = configuration.additionalInsets
        }

        if settings.interItemSpacing != configuration.interItemSpacing {
            controller.layout.settings.interItemSpacing = configuration.interItemSpacing
        }

        if settings.interSectionSpacing != configuration.interSectionSpacing {
            controller.layout.settings.interSectionSpacing = configuration.interSectionSpacing
        }

        controller.layout.keepContentAtBottomOfVisibleArea = configuration.keepContentAtBottomOfVisibleArea
        controller.layout.keepContentOffsetAtBottomOnBatchUpdates = configuration.keepContentOffsetAtBottomOnBatchUpdates
        controller.layout.processOnlyVisibleItemsOnAnimatedBatchUpdates = configuration.processOnlyVisibleItemsOnAnimatedBatchUpdates
    }

    func applyInsetsIfNeeded(to controller: ScrollEngineController) {
        let newInsets = parent.contentInsets
        guard controller.collectionView.contentInset != newInsets else { return }

        if !isUserInitiatedScrolling(controller) {
            pendingInsetSnapshot = stableSnapshot(for: controller)
        }

        controller.collectionView.contentInset = newInsets
        controller.collectionView.scrollIndicatorInsets = newInsets
    }

    func applyDataUpdateIfNeeded(to controller: ScrollEngineController) -> Bool {
        guard parent.items != renderedItems else {
            return false
        }

        if renderedItems.isEmpty {
            if parent.items.isEmpty {
                reloadAll(controller)
            } else {
                initialLoad(controller)
            }
            return false
        }

        if parent.items.isEmpty {
            reloadAll(controller)
            return false
        }

        return applyDifferenceKitUpdate(to: controller)
    }

    func initialLoad(_ controller: ScrollEngineController) {
        renderedItems = parent.items
        renderedContentVersions = parent.contentVersions
        renderedWidth = controller.collectionView.bounds.width
        controller.collectionView.reloadData()
        controller.collectionView.layoutIfNeeded()
        controller.collectionView.contentOffset = bottomContentOffset(
            for: controller.collectionView,
            layout: controller.layout
        )
        publishViewportSignals(controller.collectionView)
    }

    func applyScrollCommandIfNeeded(to controller: ScrollEngineController) -> Bool {
        guard lastAppliedScrollCommandToken != parent.scrollCommandToken else { return false }
        lastAppliedScrollCommandToken = parent.scrollCommandToken

        switch parent.scrollCommand {
        case .none:
            return false

        case .scrollToBottom(let animated):
            return scrollToBottom(controller, animated: animated)

        case .scrollToItem(let id, let position, let animated):
            return scrollToItem(controller, id: id, position: position, animated: animated)
        }
    }
}

private extension ScrollEngineCoordinator {
    func reloadAll(_ controller: ScrollEngineController) {
        let snapshot = stableSnapshot(for: controller)

        renderedItems = parent.items
        renderedContentVersions = parent.contentVersions
        renderedWidth = controller.collectionView.bounds.width
        controller.collectionView.reloadData()
        controller.collectionView.layoutIfNeeded()

        if parent.items.isEmpty {
            // Nothing left to hold a place on: back to the top, without
            // animating. Restoring the old rows' snapshot left the offset
            // past the end of no content, a scroll animation that never ends
            // started, and the next page waited behind it (isBusy) until a
            // drag drained it: a chat opened again after Group info was blank.
            controller.collectionView.setContentOffset(
                CGPoint(x: controller.collectionView.contentOffset.x, y: -controller.collectionView.adjustedContentInset.top),
                animated: false
            )
        } else if let snapshot {
            controller.layout.restoreContentOffset(with: snapshot)
        }

        publishViewportSignals(controller.collectionView)
    }

    func applyDifferenceKitUpdate(to controller: ScrollEngineController) -> Bool {
        let source = renderedItems.map(ScrollEngineDiffItem.init)
        let target = parent.items.map(ScrollEngineDiffItem.init)
        let changeset = StagedChangeset(source: source, target: target)

        guard !changeset.isEmpty else {
            renderedItems = parent.items
            return false
        }

        let policy = ScrollEngineDataUpdatePolicy.resolve(
            sourceIDs: renderedItems.map(\.id),
            targetIDs: parent.items.map(\.id),
            wasAtBottom: isAtBottom(controller.collectionView),
            isUserScrolling: isUserInitiatedScrolling(controller)
        )
        // ChatLayout preserves the visible content during batch updates. Its
        // position snapshots are index-path based and are invalid after prepends.
        let animated = policy.shouldKeepPosition
        isApplyingUpdate = true

        // Finished when the collection view's batch animations are, not a
        // CATransaction's: a transaction's completion waits for every
        // animation added in it, and a row inserted with a spinner (a pending
        // send) adds one that never ends, so the list stopped taking updates
        // -- a sent file stayed "pending", a bubble that grew was left under
        // the composer.
        let finish = { [weak self, weak controller] in
            guard let self, let controller else { return }

            if policy.shouldStickToBottom {
                UIView.performWithoutAnimation {
                    controller.collectionView.layoutIfNeeded()
                    controller.collectionView.contentOffset = self.bottomContentOffset(
                        for: controller.collectionView,
                        layout: controller.layout
                    )
                }
            }

            self.isApplyingUpdate = false
            self.publishViewportSignals(controller.collectionView)

            if policy.didPrependAtTop, !self.parent.isLoadingOlder, self.isInTopTriggerZone(controller.collectionView) {
                self.hasTriggeredTopLoad = true
                self.parent.onReachedTop()
            }

            self.drainPendingUpdate()
        }

        let apply = {
            controller.collectionView.reload(
                using: changeset,
                interrupt: { $0.changeCount > 300 },
                setData: { data in
                    self.renderedItems = data.map(\.base)
                }
            )
        }

        if animated {
            apply()
        } else {
            UIView.performWithoutAnimation {
                apply()
            }
        }

        controller.collectionView.performBatchUpdates(nil) { _ in finish() }
        return true
    }
}

private extension ScrollEngineCoordinator {
    func scrollToBottom(_ controller: ScrollEngineController, animated: Bool) -> Bool {
        guard !renderedItems.isEmpty else { return false }

        let targetOffset = bottomContentOffset(for: controller.collectionView, layout: controller.layout)

        guard targetOffset != controller.collectionView.contentOffset else {
            publishViewportSignals(controller.collectionView)
            return false
        }

        if animated {
            controller.collectionView.setContentOffset(targetOffset, animated: true)
            return controller.collectionView.isScrollAnimating
        }

        controller.collectionView.contentOffset = targetOffset
        publishViewportSignals(controller.collectionView)
        drainPendingUpdate()
        return false
    }

    func scrollToItem(_ controller: ScrollEngineController, id: Item.ID, position: ScrollEngineScrollPosition, animated: Bool) -> Bool {
        guard let itemIndex = renderedItems.firstIndex(where: { $0.id == id }) else { return false }

        let scrollPosition: UICollectionView.ScrollPosition = switch position {
        case .top: .top
        case .center: .centeredVertically
        case .bottom: .bottom
        }

        controller.collectionView.scrollToItem(
            at: IndexPath(item: itemIndex, section: 0),
            at: scrollPosition,
            animated: animated
        )

        if animated, controller.collectionView.isScrollAnimating {
            return true
        }

        publishViewportSignals(controller.collectionView)
        drainPendingUpdate()
        return false
    }
}

private extension ScrollEngineCoordinator {
    func drainPendingUpdate() {
        guard let controller else { return }
        if pendingWidthRemeasure {
            remeasureIfWidthChanged(controller)
        }
        guard let pendingParent else { return }
        self.pendingParent = nil
        parent = pendingParent
        update(controller: controller)
    }

    func stableSnapshot(for controller: ScrollEngineController) -> ChatLayoutPositionSnapshot? {
        guard !renderedItems.isEmpty else { return nil }
        let edge: ChatLayoutPositionSnapshot.Edge = isAtBottom(controller.collectionView) ? .bottom : .top
        return controller.layout.getContentOffsetSnapshot(from: edge)
    }
}

private extension ScrollEngineCoordinator {
    func bottomContentOffset(for collectionView: UICollectionView, layout: CollectionViewChatLayout) -> CGPoint {
        let rawY = layout.collectionViewContentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom
        let minY = -collectionView.adjustedContentInset.top
        return CGPoint(x: collectionView.contentOffset.x, y: max(minY, rawY))
    }

    var hasNewScrollCommand: Bool {
        lastAppliedScrollCommandToken != parent.scrollCommandToken && parent.scrollCommand != .none
    }

    var pendingParentHasNewScrollCommand: Bool {
        guard let pendingParent else { return false }
        return lastAppliedScrollCommandToken != pendingParent.scrollCommandToken
            && pendingParent.scrollCommand != .none
    }

    func isUserInteracting(_ controller: ScrollEngineController) -> Bool {
        controller.collectionView.isTracking || controller.collectionView.isDragging
    }

    func isUserInitiatedScrolling(_ controller: ScrollEngineController) -> Bool {
        isUserInteracting(controller) || controller.collectionView.isDecelerating
    }

    func interruptActiveScrolling(_ scrollView: UIScrollView) {
        guard scrollView.isDecelerating || scrollView.isScrollAnimating else { return }

        isInterruptingScroll = true
        pendingInsetSnapshot = nil
        pendingSizeSnapshot = nil
        isScrollingToTop = false
        scrollView.stopScrollingAndZooming()
        isInterruptingScroll = false
    }

    func isAtBottom(_ scrollView: UIScrollView) -> Bool {
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        return scrollView.contentSize.height - visibleBottom <= 20
    }

    func isInTopTriggerZone(_ scrollView: UIScrollView) -> Bool {
        let topThreshold = -scrollView.adjustedContentInset.top + 40
        return scrollView.contentOffset.y <= topThreshold
    }

    func publishViewportSignals(_ scrollView: UIScrollView) {
        let atBottom = isAtBottom(scrollView)
        let visibleIDs = visibleItemIDs(in: scrollView)
        pendingViewportState = (atBottom, visibleIDs.top, visibleIDs.bottom)

        guard !isViewportPublicationScheduled else { return }
        isViewportPublicationScheduled = true

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isViewportPublicationScheduled = false

            guard let state = self.pendingViewportState else { return }
            self.pendingViewportState = nil
            self.parent.onIsAtBottomChanged(state.isAtBottom)
            self.parent.onVisibleItemsChanged(state.topID, state.bottomID)
        }
    }

    func visibleItemIDs(in scrollView: UIScrollView) -> (top: Item.ID?, bottom: Item.ID?) {
        guard let collectionView = scrollView as? UICollectionView else {
            return (nil, nil)
        }

        let visibleRect = CGRect(
            x: collectionView.contentOffset.x + collectionView.adjustedContentInset.left,
            y: collectionView.contentOffset.y + collectionView.adjustedContentInset.top,
            width: max(
                0,
                collectionView.bounds.width
                    - collectionView.adjustedContentInset.left
                    - collectionView.adjustedContentInset.right
            ),
            height: max(
                0,
                collectionView.bounds.height
                    - collectionView.adjustedContentInset.top
                    - collectionView.adjustedContentInset.bottom
            )
        )
        let visibleIndexPaths = collectionView.indexPathsForVisibleItems
            .filter { indexPath in
                guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
                    return false
                }
                return attributes.frame.intersects(visibleRect)
            }
            .sorted()
        let topID = visibleIndexPaths.first.flatMap { renderedItems[safe: $0.item]?.id }
        let bottomID = visibleIndexPaths.last.flatMap { renderedItems[safe: $0.item]?.id }
        return (topID, bottomID)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}

// MARK: - Self sizing cell
@MainActor final class ScrollEngineHostingCell: UICollectionViewCell {
    weak var collectionView: UICollectionView?

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // swiftlint:disable:next force_cast
        let fittedAttributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes

        let availableWidth = collectionView?.bounds.width ?? layoutAttributes.size.width

        setNeedsLayout()
        layoutIfNeeded()

        let targetSize = CGSize(
            width: availableWidth,
            height: UIView.layoutFittingCompressedSize.height
        )

        let fittedSize = contentView.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )

        fittedAttributes.size.width = availableWidth
        fittedAttributes.size.height = ceil(fittedSize.height)
        return fittedAttributes
    }
}
