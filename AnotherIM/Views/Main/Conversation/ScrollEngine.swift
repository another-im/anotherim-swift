import ChatLayout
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

enum ScrollEngineItemAlignment: Equatable {
    case leading
    case trailing
    case fullWidth
}

@MainActor final class ScrollEngineController: UIViewController {
    let layout = CollectionViewChatLayout()
    lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    var willTransitionBlock: (() -> Void)?
    var didTransitionBlock: (() -> Void)?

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

@MainActor struct ScrollEngineListView<Item: Identifiable & Equatable, CellContent: View>: UIViewControllerRepresentable where Item.ID: Hashable {
    // required init
    var items: [Item]
    var alignment: (Item) -> ScrollEngineItemAlignment

    // otional
    var isLoadingOlder: Bool = false
    var contentInsets: UIEdgeInsets = .zero
    var scrollCommand: ScrollEngineScrollCommand<Item.ID> = .none
    var scrollCommandToken: UInt64 = 0
    var configuration: ScrollEngineListConfiguration = .init()
    var onReachedTop: () -> Void = {}
    var onIsAtBottomChanged: (Bool) -> Void = { _ in }
    var onVisibleItemsChanged: (Item.ID?, Item.ID?) -> Void = { _, _ in }
    var cellContent: (Item) -> CellContent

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

@MainActor
final class ScrollEngineCoordinator<Item: Identifiable & Equatable, CellContent: View>: NSObject, UICollectionViewDelegate, UICollectionViewDataSource {
    typealias Props = ScrollEngineListView<Item, CellContent>

    private enum InferredPatch {
        case none
        case reloadAll
        case prepend(ids: [Item.ID])
        case append(ids: [Item.ID])
        case reloadItems(ids: [Item.ID])
    }

    var parent: Props

    private weak var controller: ScrollEngineController?
    private var renderedItems: [Item] = []
    private var pendingParent: Props?
    private var pendingInsetSnapshot: ChatLayoutPositionSnapshot?
    private var pendingSizeSnapshot: ChatLayoutPositionSnapshot?
    private var lastAppliedScrollCommandToken: UInt64 = 0
    private var isApplyingUpdate = false
    private var isChangingSize = false
    private var isProgrammaticScroll = false
    private var isScrollingToTop = false
    private var hasTriggeredTopLoad = false

    private let reuseIdentifier = "ChatLayoutListHostingCell"

    private var isBusy: Bool {
        isApplyingUpdate || isChangingSize || isProgrammaticScroll
    }

    init(parent: Props) {
        self.parent = parent
    }

    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        renderedItems.count
    }

    func numberOfSections(in _: UICollectionView) -> Int {
        1
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: reuseIdentifier, for: indexPath)
        let item = renderedItems[indexPath.item]
        cell.contentConfiguration = UIHostingConfiguration {
            parent.cellContent(item)
        }
        .margins(.all, 0)
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        publishViewportSignals(scrollView)

        guard !parent.isLoadingOlder, !isBusy, !isScrollingToTop else { return }

        let topThreshold = -scrollView.adjustedContentInset.top + scrollView.bounds.height
        let isInTopTriggerZone = scrollView.contentOffset.y <= topThreshold

        if isInTopTriggerZone {
            guard !hasTriggeredTopLoad else { return }
            hasTriggeredTopLoad = true
            parent.onReachedTop()
            return
        }

        hasTriggeredTopLoad = false
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isScrollingToTop = false
        isProgrammaticScroll = false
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
        switch parent.alignment(renderedItems[indexPath.item]) {
        case .leading:
            .leading

        case .trailing:
            .trailing

        case .fullWidth:
            .fullWidth
        }
    }
}

private extension ScrollEngineCoordinator {
    func attach(to controller: ScrollEngineController) {
        self.controller = controller

        controller.collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: reuseIdentifier)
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
            self.pendingSizeSnapshot = controller.layout.getContentOffsetSnapshot(from: .bottom)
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
    }

    func update(controller: ScrollEngineController) {
        applyConfiguration(to: controller)
        applyInsetsIfNeeded(to: controller)

        guard !isBusy else {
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
            pendingInsetSnapshot = controller.layout.getContentOffsetSnapshot(from: .bottom)
        }

        controller.collectionView.contentInset = newInsets
        controller.collectionView.scrollIndicatorInsets = newInsets
    }

    func applyDataUpdateIfNeeded(to controller: ScrollEngineController) -> Bool {
        let patch = inferPatch(old: renderedItems, new: parent.items)

        switch patch {
        case .none:
            return false

        case .reloadAll:
            reloadAll(controller)
            return false

        case .prepend(let ids):
            return prepend(controller, ids: ids)

        case .append(let ids):
            return append(controller, ids: ids)

        case .reloadItems(let ids):
            return reloadItems(controller, ids: ids)
        }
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
    private func inferPatch(old: [Item], new: [Item]) -> InferredPatch {
        guard old != new else { return .none }
        guard !old.isEmpty, !new.isEmpty else { return .reloadAll }

        if let ids = prependedIDs(old: old, new: new) {
            return .prepend(ids: ids)
        }

        if let ids = appendedIDs(old: old, new: new) {
            return .append(ids: ids)
        }

        if sameIdentityOrder(lhs: old, rhs: new) {
            let ids = zip(old, new)
                .compactMap { oldItem, newItem in
                    oldItem == newItem ? nil : newItem.id
                }
            return ids.isEmpty ? .none : .reloadItems(ids: ids)
        }

        return .reloadAll
    }

    func reloadAll(_ controller: ScrollEngineController) {
        let snapshot = stableSnapshot(for: controller)

        renderedItems = parent.items
        controller.collectionView.reloadData()
        controller.collectionView.layoutIfNeeded()

        if let snapshot {
            controller.layout.restoreContentOffset(with: snapshot)
        }

        publishViewportSignals(controller.collectionView)
    }

    func prepend(_ controller: ScrollEngineController, ids: [Item.ID]) -> Bool {
        guard canApplyPrepend(ids: ids) else {
            reloadAll(controller)
            return false
        }

        let indexPaths = indexPaths(for: ids, in: parent.items)
        guard ids.count == indexPaths.count else {
            reloadAll(controller)
            return false
        }

        return applyBatchMutation(to: controller, snapshot: controller.layout.getContentOffsetSnapshot(from: .top)) {
            controller.collectionView.insertItems(at: indexPaths)
        }
    }

    func append(_ controller: ScrollEngineController, ids: [Item.ID]) -> Bool {
        guard canApplyAppend(ids: ids) else {
            reloadAll(controller)
            return false
        }

        let indexPaths = indexPaths(for: ids, in: parent.items)
        guard ids.count == indexPaths.count else {
            reloadAll(controller)
            return false
        }

        return applyBatchMutation(to: controller, snapshot: stableSnapshot(for: controller)) {
            controller.collectionView.insertItems(at: indexPaths)
        }
    }

    func reloadItems(_ controller: ScrollEngineController, ids: [Item.ID]) -> Bool {
        guard !ids.isEmpty else {
            renderedItems = parent.items
            return false
        }

        guard sameIdentityOrder(lhs: renderedItems, rhs: parent.items) else {
            reloadAll(controller)
            return false
        }

        let indexPaths = indexPaths(for: ids, in: parent.items)
        guard ids.count == indexPaths.count else {
            reloadAll(controller)
            return false
        }

        return applyBatchMutation(to: controller, snapshot: stableSnapshot(for: controller)) {
            controller.collectionView.reloadItems(at: indexPaths)
        }
    }

    func applyBatchMutation(to controller: ScrollEngineController, snapshot: ChatLayoutPositionSnapshot?, updates: @escaping () -> Void) -> Bool {
        let animated = !isUserInitiatedScrolling(controller)

        performBatchUpdate(
            controller,
            animated: animated,
            updates: {
                self.renderedItems = self.parent.items
                updates()
            },
            completion: {
                if let snapshot {
                    controller.layout.restoreContentOffset(with: snapshot)
                }
            }
        )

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
            isProgrammaticScroll = true
            controller.collectionView.setContentOffset(targetOffset, animated: true)
            return true
        }

        controller.collectionView.contentOffset = targetOffset
        publishViewportSignals(controller.collectionView)
        drainPendingUpdate()
        return false
    }

    func scrollToItem(_ controller: ScrollEngineController, id: Item.ID, position: ScrollEngineScrollPosition, animated: Bool) -> Bool {
        guard let itemIndex = renderedItems.firstIndex(where: { $0.id == id }) else { return false }

        let scrollPosition: UICollectionView.ScrollPosition = switch position {
        case .top:
            .top

        case .center:
            .centeredVertically

        case .bottom:
            .bottom
        }

        if animated {
            isProgrammaticScroll = true
        }

        controller.collectionView.scrollToItem(
            at: IndexPath(item: itemIndex, section: 0),
            at: scrollPosition,
            animated: animated
        )

        guard !animated else { return true }

        publishViewportSignals(controller.collectionView)
        drainPendingUpdate()
        return false
    }
}

private extension ScrollEngineCoordinator {
    func performBatchUpdate(_ controller: ScrollEngineController, animated: Bool, updates: @escaping () -> Void, completion: @escaping () -> Void) {
        isApplyingUpdate = true

        let apply = {
            controller.collectionView.performBatchUpdates(updates) { _ in
                completion()
                self.isApplyingUpdate = false
                self.publishViewportSignals(controller.collectionView)
                self.drainPendingUpdate()
            }
        }

        if animated {
            apply()
            return
        }

        UIView.performWithoutAnimation {
            apply()
        }
    }

    func drainPendingUpdate() {
        guard let controller, let pendingParent else { return }
        self.pendingParent = nil
        parent = pendingParent
        update(controller: controller)
    }

    func stableSnapshot(for controller: ScrollEngineController) -> ChatLayoutPositionSnapshot? {
        renderedItems.isEmpty || isAtBottom(controller.collectionView)
            ? bottomSnapshot()
            : controller.layout.getContentOffsetSnapshot(from: .top)
    }

    func bottomSnapshot() -> ChatLayoutPositionSnapshot {
        ChatLayoutPositionSnapshot(indexPath: IndexPath(item: 0, section: 0), edge: .bottom)
    }
}

private extension ScrollEngineCoordinator {
    func bottomContentOffset(for collectionView: UICollectionView, layout: CollectionViewChatLayout) -> CGPoint {
        let rawY = layout.collectionViewContentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom
        let minY = -collectionView.adjustedContentInset.top
        return CGPoint(x: collectionView.contentOffset.x, y: max(minY, rawY))
    }

    func isUserInitiatedScrolling(_ controller: ScrollEngineController) -> Bool {
        controller.collectionView.isDragging || controller.collectionView.isDecelerating
    }

    func isAtBottom(_ scrollView: UIScrollView) -> Bool {
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        return scrollView.contentSize.height - visibleBottom <= 20
    }

    func sameIdentityOrder(lhs: [Item], rhs: [Item]) -> Bool {
        guard lhs.count == rhs.count else { return false }

        for (leftItem, rightItem) in zip(lhs, rhs) {
            // swiftlint:disable:next for_where
            if leftItem.id != rightItem.id {
                return false
            }
        }

        return true
    }

    func prependedIDs(old: [Item], new: [Item]) -> [Item.ID]? {
        guard new.count > old.count else { return nil }

        let prefixCount = new.count - old.count
        let oldIDs = old.map(\.id)
        let tailIDs = Array(new.dropFirst(prefixCount).map(\.id))

        guard tailIDs == oldIDs else { return nil }
        return Array(new.prefix(prefixCount).map(\.id))
    }

    func appendedIDs(old: [Item], new: [Item]) -> [Item.ID]? {
        guard new.count > old.count else { return nil }

        let suffixCount = new.count - old.count
        let oldIDs = old.map(\.id)
        let headIDs = Array(new.dropLast(suffixCount).map(\.id))

        guard headIDs == oldIDs else { return nil }
        return Array(new.suffix(suffixCount).map(\.id))
    }

    func canApplyPrepend(ids: [Item.ID]) -> Bool {
        guard !ids.isEmpty, !renderedItems.isEmpty, parent.items.count == renderedItems.count + ids.count else {
            return false
        }

        let prefixIds = Array(parent.items.prefix(ids.count).map(\.id))
        let tailIds = Array(parent.items.dropFirst(ids.count).map(\.id))
        return prefixIds == ids && tailIds == renderedItems.map(\.id)
    }

    func canApplyAppend(ids: [Item.ID]) -> Bool {
        guard !ids.isEmpty, !renderedItems.isEmpty, parent.items.count == renderedItems.count + ids.count else {
            return false
        }

        let suffixIds = Array(parent.items.suffix(ids.count).map(\.id))
        let headIds = Array(parent.items.dropLast(ids.count).map(\.id))
        return suffixIds == ids && headIds == renderedItems.map(\.id)
    }

    func indexPaths(for ids: [Item.ID], in items: [Item]) -> [IndexPath] {
        guard !ids.isEmpty else { return [] }

        let idsSet = Set(ids)
        var result: [IndexPath] = []
        result.reserveCapacity(ids.count)

        for (index, item) in items.enumerated() where idsSet.contains(item.id) {
            result.append(IndexPath(item: index, section: 0))
        }

        return result.sorted()
    }

    func publishViewportSignals(_ scrollView: UIScrollView) {
        parent.onIsAtBottomChanged(isAtBottom(scrollView))

        guard let collectionView = scrollView as? UICollectionView else {
            parent.onVisibleItemsChanged(nil, nil)
            return
        }

        let visibleIndexPaths = collectionView.indexPathsForVisibleItems.sorted()
        let topId = visibleIndexPaths.first.flatMap { renderedItems[safe: $0.item]?.id }
        let bottomId = visibleIndexPaths.last.flatMap { renderedItems[safe: $0.item]?.id }
        parent.onVisibleItemsChanged(topId, bottomId)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}
