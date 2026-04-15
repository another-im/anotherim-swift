import ChatLayout
import SwiftUI
import UIKit

// MARK: - Config
public struct ScrollEngineListConfiguration: Equatable {
    public var additionalInsets: UIEdgeInsets
    public var interItemSpacing: CGFloat
    public var interSectionSpacing: CGFloat
    public var keepContentAtBottomOfVisibleArea: Bool
    public var keepContentOffsetAtBottomOnBatchUpdates: Bool
    public var processOnlyVisibleItemsOnAnimatedBatchUpdates: Bool
    public var estimatedItemSize: CGSize

    public init(
        additionalInsets: UIEdgeInsets = .zero,
        interItemSpacing: CGFloat = 0,
        interSectionSpacing: CGFloat = 0,
        keepContentAtBottomOfVisibleArea: Bool = true,
        keepContentOffsetAtBottomOnBatchUpdates: Bool = true,
        processOnlyVisibleItemsOnAnimatedBatchUpdates: Bool = true,
        estimatedItemSize: CGSize = CGSize(width: 250, height: 44)
    ) {
        self.additionalInsets = additionalInsets
        self.interItemSpacing = interItemSpacing
        self.interSectionSpacing = interSectionSpacing
        self.keepContentAtBottomOfVisibleArea = keepContentAtBottomOfVisibleArea
        self.keepContentOffsetAtBottomOnBatchUpdates = keepContentOffsetAtBottomOnBatchUpdates
        self.processOnlyVisibleItemsOnAnimatedBatchUpdates =
            processOnlyVisibleItemsOnAnimatedBatchUpdates
        self.estimatedItemSize = estimatedItemSize
    }
}

// MARK: - Structure for Update
public enum ScrollEngineUpdate<ItemID: Hashable>: Equatable {
    case none
    case reloadAll
    case prepend(ids: [ItemID])
    case append(ids: [ItemID])
    case reloadItems(ids: [ItemID])
}

// MARK: - Scroll Engine controller based on ChatLayout layouting library
@MainActor public final class ScrollEngineController: UIViewController {
    fileprivate let layout = CollectionViewChatLayout()
    fileprivate lazy var collectionView = UICollectionView(
        frame: .zero,
        collectionViewLayout: layout
    )

    fileprivate var willTransitionBlock: (() -> Void)?
    fileprivate var didTransitionBlock: (() -> Void)?

    override public func viewDidLoad() {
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

    override public func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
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

// MARK: - Scroll Engine SwiftUI wrapper (ListView)
// swiftlint:disable:next type_body_length
@MainActor public struct ScrollEngineListView<Item: Identifiable & Equatable, CellContent: View>: UIViewControllerRepresentable where Item.ID: Hashable {
    public var items: [Item]
    public var update: ScrollEngineUpdate<Item.ID>
    public var updateToken: UInt64
    public var isLoadingOlder: Bool
    public var contentInsets: UIEdgeInsets
    public var scrollToBottomToken: UInt64
    public var scrollToBottomAnimated: Bool
    public var configuration: ScrollEngineListConfiguration
    public var alignment: (Item) -> ChatItemAlignment
    public var onReachedTop: () -> Void
    public var onIsAtBottomChanged: (Bool) -> Void
    public var cellContent: (Item) -> CellContent

    public init(
        items: [Item],
        update: ScrollEngineUpdate<Item.ID>,
        updateToken: UInt64,
        isLoadingOlder: Bool,
        contentInsets: UIEdgeInsets,
        scrollToBottomToken: UInt64 = 0,
        scrollToBottomAnimated: Bool = true,
        configuration: ScrollEngineListConfiguration = .init(),
        alignment: @escaping (Item) -> ChatItemAlignment,
        onReachedTop: @escaping () -> Void = {},
        onIsAtBottomChanged: @escaping (Bool) -> Void = { _ in },
        @ViewBuilder cellContent: @escaping (Item) -> CellContent
    ) {
        self.items = items
        self.update = update
        self.updateToken = updateToken
        self.isLoadingOlder = isLoadingOlder
        self.contentInsets = contentInsets
        self.scrollToBottomToken = scrollToBottomToken
        self.scrollToBottomAnimated = scrollToBottomAnimated
        self.configuration = configuration
        self.alignment = alignment
        self.onReachedTop = onReachedTop
        self.onIsAtBottomChanged = onIsAtBottomChanged
        self.cellContent = cellContent
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIViewController(context: Context) -> ScrollEngineController {
        let controller = ScrollEngineController()
        context.coordinator.attach(to: controller)
        return controller
    }

    public func updateUIViewController(_ controller: ScrollEngineController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(controller: controller)
    }

    // swiftlint:disable:next type_body_length
    @MainActor public final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate, ChatLayoutDelegate {
        fileprivate var parent: ScrollEngineListView
        private weak var controller: ScrollEngineController?
        private var renderedItems: [Item] = []
        private var lastAppliedUpdateToken: UInt64 = 0
        private var lastScrollToBottomToken: UInt64 = 0
        private var pendingParent: ScrollEngineListView?
        private var pendingInsetSnapshot: ChatLayoutPositionSnapshot?
        private var pendingSizeSnapshot: ChatLayoutPositionSnapshot?
        private var isApplyingUpdate = false
        private var isChangingSize = false
        private var isProgrammaticScroll = false
        private var isScrollingToTop = false
        private var didTriggerTopLoad = false

        private let reuseIdentifier = "ChatLayoutListHostingCell"

        fileprivate init(parent: ScrollEngineListView) {
            self.parent = parent
        }

        fileprivate func attach(to controller: ScrollEngineController) {
            self.controller = controller

            controller.collectionView.register(
                UICollectionViewCell.self,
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
                self.drainPendingUpdate(forceReload: true)
            }
        }

        fileprivate func update(controller: ScrollEngineController) {
            applyConfiguration(controller)
            applyInsets(controller)

            guard !isBusy else {
                pendingParent = parent
                return
            }

            applyDataUpdate(controller)
            applyScrollToBottom(controller)
            parent.onIsAtBottomChanged(isAtBottom(controller.collectionView))
        }

        private var isBusy: Bool {
            isApplyingUpdate || isChangingSize || isProgrammaticScroll
        }

        private func applyConfiguration(_ controller: ScrollEngineController) {
            let settings = controller.layout.settings
            if settings.additionalInsets != parent.configuration.additionalInsets {
                controller.layout.settings.additionalInsets = parent.configuration.additionalInsets
            }
            if settings.interItemSpacing != parent.configuration.interItemSpacing {
                controller.layout.settings.interItemSpacing = parent.configuration.interItemSpacing
            }
            if settings.interSectionSpacing != parent.configuration.interSectionSpacing {
                controller.layout.settings.interSectionSpacing = parent.configuration.interSectionSpacing
            }

            controller.layout.keepContentAtBottomOfVisibleArea =
                parent.configuration.keepContentAtBottomOfVisibleArea
            controller.layout.keepContentOffsetAtBottomOnBatchUpdates =
                parent.configuration.keepContentOffsetAtBottomOnBatchUpdates
            controller.layout.processOnlyVisibleItemsOnAnimatedBatchUpdates =
                parent.configuration.processOnlyVisibleItemsOnAnimatedBatchUpdates
        }

        private func applyInsets(_ controller: ScrollEngineController) {
            let oldInsets = controller.collectionView.contentInset
            let newInsets = parent.contentInsets

            guard oldInsets != newInsets else { return }

            if !isUserInitiatedScrolling(controller) {
                pendingInsetSnapshot = controller.layout.getContentOffsetSnapshot(from: .bottom)
            }

            controller.collectionView.contentInset = newInsets
            controller.collectionView.scrollIndicatorInsets = newInsets
        }

        private func applyDataUpdate(_ controller: ScrollEngineController) {
            let needsInitialLoad = renderedItems.isEmpty && !parent.items.isEmpty
            let needsRecoveryReload =
                parent.items != renderedItems && lastAppliedUpdateToken == parent.updateToken

            if needsInitialLoad || needsRecoveryReload {
                reloadAll(controller)
                return
            }

            guard lastAppliedUpdateToken != parent.updateToken else { return }
            lastAppliedUpdateToken = parent.updateToken

            switch parent.update {
            case .none:
                if parent.items != renderedItems {
                    reloadAll(controller)
                }

            case .reloadAll:
                reloadAll(controller)

            case .prepend(let ids):
                prepend(controller, ids: ids)

            case .append(let ids):
                append(controller, ids: ids)

            case .reloadItems(let ids):
                reloadItems(controller, ids: ids)
            }
        }

        private func reloadAll(_ controller: ScrollEngineController) {
            let snapshot = stableSnapshot(for: controller)
            renderedItems = parent.items
            controller.collectionView.reloadData()
            controller.collectionView.layoutIfNeeded()

            if let snapshot {
                controller.layout.restoreContentOffset(with: snapshot)
            }

            parent.onIsAtBottomChanged(isAtBottom(controller.collectionView))

            if lastAppliedUpdateToken < parent.updateToken {
                lastAppliedUpdateToken = parent.updateToken
            }
        }

        private func prepend(_ controller: ScrollEngineController, ids: [Item.ID]) {
            guard !renderedItems.isEmpty else {
                reloadAll(controller)
                return
            }

            let indexPaths = indexPaths(for: ids, in: parent.items)
            guard ids.count == indexPaths.count else {
                reloadAll(controller)
                return
            }

            let snapshot = controller.layout.getContentOffsetSnapshot(from: .top)
            let animated = !isUserInitiatedScrolling(controller)

            performBatchUpdate(
                controller,
                animated: animated,
                updates: {
                    self.renderedItems = self.parent.items
                    controller.collectionView.insertItems(at: indexPaths)
                },
                completion: {
                    if let snapshot {
                        controller.layout.restoreContentOffset(with: snapshot)
                    }
                }
            )
        }

        private func append(_ controller: ScrollEngineController, ids: [Item.ID]) {
            guard !renderedItems.isEmpty else {
                reloadAll(controller)
                return
            }

            let indexPaths = indexPaths(for: ids, in: parent.items)
            guard ids.count == indexPaths.count else {
                reloadAll(controller)
                return
            }

            let snapshot = stableSnapshot(for: controller)
            let animated = !isUserInitiatedScrolling(controller)

            performBatchUpdate(
                controller,
                animated: animated,
                updates: {
                    self.renderedItems = self.parent.items
                    controller.collectionView.insertItems(at: indexPaths)
                },
                completion: {
                    if let snapshot {
                        controller.layout.restoreContentOffset(with: snapshot)
                    }
                }
            )
        }

        private func reloadItems(_ controller: ScrollEngineController, ids: [Item.ID]) {
            guard !ids.isEmpty else {
                renderedItems = parent.items
                return
            }

            guard sameIdentityOrder(lhs: renderedItems, rhs: parent.items) else {
                reloadAll(controller)
                return
            }

            let indexPaths = indexPaths(for: ids, in: parent.items)
            guard ids.count == indexPaths.count else {
                reloadAll(controller)
                return
            }

            let snapshot = stableSnapshot(for: controller)
            let animated = !isUserInitiatedScrolling(controller)

            performBatchUpdate(
                controller,
                animated: animated,
                updates: {
                    self.renderedItems = self.parent.items
                    controller.collectionView.reloadItems(at: indexPaths)
                },
                completion: {
                    if let snapshot {
                        controller.layout.restoreContentOffset(with: snapshot)
                    }
                }
            )
        }

        private func performBatchUpdate(_ controller: ScrollEngineController, animated: Bool, updates: @escaping () -> Void, completion: @escaping () -> Void) {
            isApplyingUpdate = true

            let apply = {
                controller.collectionView.performBatchUpdates(updates) { _ in
                    completion()
                    self.isApplyingUpdate = false
                    self.parent.onIsAtBottomChanged(self.isAtBottom(controller.collectionView))
                    self.drainPendingUpdate(forceReload: true)
                }
            }

            if animated {
                apply()
            } else {
                UIView.performWithoutAnimation {
                    apply()
                }
            }
        }

        private func applyScrollToBottom(_ controller: ScrollEngineController) {
            guard lastScrollToBottomToken != parent.scrollToBottomToken else { return }
            lastScrollToBottomToken = parent.scrollToBottomToken
            guard !renderedItems.isEmpty else { return }

            let targetOffset = bottomContentOffset(
                for: controller.collectionView, layout: controller.layout
            )
            guard targetOffset != controller.collectionView.contentOffset else {
                parent.onIsAtBottomChanged(true)
                return
            }

            let finish = {
                controller.layout.restoreContentOffset(with: self.bottomSnapshot())
                self.isProgrammaticScroll = false
                self.parent.onIsAtBottomChanged(true)
                self.drainPendingUpdate(forceReload: true)
            }

            guard parent.scrollToBottomAnimated else {
                isProgrammaticScroll = true
                controller.collectionView.contentOffset = targetOffset
                finish()
                return
            }

            isProgrammaticScroll = true
            UIView.animate(
                withDuration: 0.25,
                animations: {
                    controller.collectionView.contentOffset = targetOffset
                },
                completion: { _ in
                    finish()
                }
            )
        }

        private func drainPendingUpdate(forceReload: Bool) {
            guard let controller, let pendingParent else { return }
            self.pendingParent = nil
            parent = pendingParent

            if forceReload {
                reloadAll(controller)
                applyScrollToBottom(controller)
                return
            }

            update(controller: controller)
        }

        private func stableSnapshot(for controller: ScrollEngineController) -> ChatLayoutPositionSnapshot? {
            if renderedItems.isEmpty || isAtBottom(controller.collectionView) {
                return bottomSnapshot()
            }
            return controller.layout.getContentOffsetSnapshot(from: .top)
        }

        private func bottomSnapshot() -> ChatLayoutPositionSnapshot {
            ChatLayoutPositionSnapshot(
                indexPath: IndexPath(item: 0, section: 0),
                edge: .bottom,
                offset: 0
            )
        }

        private func bottomContentOffset(for collectionView: UICollectionView, layout: CollectionViewChatLayout) -> CGPoint {
            let rawY =
                layout.collectionViewContentSize.height
                    - collectionView.bounds.height
                    + collectionView.adjustedContentInset.bottom
            let minY = -collectionView.adjustedContentInset.top
            let clampedY = max(minY, rawY)
            return CGPoint(x: collectionView.contentOffset.x, y: clampedY)
        }

        private func isUserInitiatedScrolling(_ controller: ScrollEngineController) -> Bool {
            controller.collectionView.isDragging || controller.collectionView.isDecelerating
        }

        private func isAtBottom(_ scrollView: UIScrollView) -> Bool {
            let visibleBottom =
                scrollView.contentOffset.y
                    + scrollView.bounds.height
                    - scrollView.adjustedContentInset.bottom
            return scrollView.contentSize.height - visibleBottom <= 20
        }

        private func sameIdentityOrder(lhs: [Item], rhs: [Item]) -> Bool {
            guard lhs.count == rhs.count else { return false }
            for (leftItem, rightItem) in zip(lhs, rhs) {
                // swiftlint:disable:next for_where
                if leftItem.id != rightItem.id {
                    return false
                }
            }

            return true
        }

        private func indexPaths(for ids: [Item.ID], in items: [Item]) -> [IndexPath] {
            guard !ids.isEmpty else { return [] }

            let idsSet = Set(ids)
            var result: [IndexPath] = []
            result.reserveCapacity(ids.count)

            for (index, item) in items.enumerated() where idsSet.contains(item.id) {
                result.append(IndexPath(item: index, section: 0))
            }

            return result.sorted()
        }

        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            parent.onIsAtBottomChanged(isAtBottom(scrollView))

            guard !parent.isLoadingOlder, !isBusy, !isScrollingToTop else { return }
            let topThreshold = -scrollView.adjustedContentInset.top + scrollView.bounds.height
            let isInTopTriggerZone = scrollView.contentOffset.y <= topThreshold

            if isInTopTriggerZone {
                guard !didTriggerTopLoad else { return }
                didTriggerTopLoad = true
                parent.onReachedTop()
            } else {
                didTriggerTopLoad = false
            }
        }

        public func scrollViewDidChangeAdjustedContentInset(_: UIScrollView) {
            guard let controller else { return }
            guard let pendingInsetSnapshot, !isUserInitiatedScrolling(controller) else { return }
            self.pendingInsetSnapshot = nil
            controller.layout.restoreContentOffset(with: pendingInsetSnapshot)
        }

        public func scrollViewShouldScrollToTop(_: UIScrollView) -> Bool {
            guard !isBusy else { return false }
            isScrollingToTop = true
            return true
        }

        public func scrollViewDidScrollToTop(_: UIScrollView) {
            isScrollingToTop = false
            didTriggerTopLoad = true
            guard !parent.isLoadingOlder else { return }
            parent.onReachedTop()
        }

        public func scrollViewDidEndScrollingAnimation(_: UIScrollView) {
            isScrollingToTop = false
        }

        public func numberOfSections(in _: UICollectionView) -> Int {
            1
        }

        public func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
            renderedItems.count
        }

        public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: reuseIdentifier,
                for: indexPath
            )
            let item = renderedItems[indexPath.item]

            cell.contentConfiguration = UIHostingConfiguration {
                parent.cellContent(item)
            }
            .margins(.all, 0)

            return cell
        }

        public func alignmentForItem(_: CollectionViewChatLayout, at indexPath: IndexPath) -> ChatItemAlignment {
            parent.alignment(renderedItems[indexPath.item])
        }

        public func sizeForItem(_: CollectionViewChatLayout, at _: IndexPath) -> ItemSize {
            .estimated(parent.configuration.estimatedItemSize)
        }
    }
}
