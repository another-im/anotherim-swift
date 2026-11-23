import SwiftUI
import UIKit

// swiftlint:disable file_length

// The chat's list: a collection view over `ScrollEngineLayout`, hosting
// SwiftUI rows, that keeps the reader where they are through everything
// that changes under them. The screen hands it the rows and hears whether
// the list is at its newest row; the engine turns each new list into one
// batch update (`ScrollEngineDiff`) and lands it on the reader's anchor
// (`ScrollEngineAnchor`). Row heights are measured once per row content
// and width, and estimated from the rows measured so far before that.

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

/// Where the reader is, at the newest row too: the row under the top
/// edge and how far its top is from it. What a list tells the screen as
/// it moves, and what a list made anew is handed to open where the last
/// one was left.
struct ScrollEngineReaderPlace<ItemID: Hashable>: Equatable {
    let id: ItemID
    let offset: CGFloat
}

/// What a row says about its height before a cell has measured it: rows
/// of one class (a day separator, a message) are estimated from the ones
/// of that class measured so far.
protocol ScrollEngineRow {
    var estimateClass: Int { get }
    /// A row the reader does not read (a day separator): rows landing
    /// above keep the row below it in place, and it moves up with them.
    var isPassedOver: Bool { get }
}

extension ScrollEngineRow {
    var estimateClass: Int { 0 }
    var isPassedOver: Bool { false }
}

/// A row's content says it is another height now, its data unchanged (a
/// picture's own proportions known once its preview is decoded). A row is
/// measured once per content and width; this opens the measurement again
/// for the row it is in, the reader kept where they are.
struct ScrollEngineRowResize {
    fileprivate let action: @MainActor () -> Void

    @MainActor func callAsFunction() {
        action()
    }
}

extension EnvironmentValues {
    /// Set on each row the list hosts; nothing outside one.
    @Entry var scrollEngineRowResized = ScrollEngineRowResize(action: {})
}

@MainActor final class ScrollEngineController: UIViewController {
    let layout = ScrollEngineLayout()
    lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    /// After every layout of the list: the coordinator checks its width.
    var didLayoutBlock: (() -> Void)?
    /// The reader's place, taken before the list is laid out at another
    /// size (the keyboard, a rotation, a resized window) and put back
    /// after: UIKit keeps the offset, which leaves the end of the chat
    /// under the keyboard.
    private var lastSize: CGSize = .zero
    private var anchorAcrossLayout: ScrollEngineAnchor?
    /// Where a list handed its rows before it had a size opens.
    var anchorAtBirth: () -> ScrollEngineAnchor = { .bottom }
    /// The list has been laid out at a size: its offset says where the reader is.
    var isLaidOut: Bool { lastSize != .zero }

    /// how far the keyboard covers the list above the bottom safe area: the list keeps its size
    /// under the keyboard and takes it as an inset, so a keyboard dragged down lays nothing out again
    var keyboardOverlap: CGFloat {
        // before the list is in a window at a size the guide has no frame, and the whole height would read as covered
        let guide = view.keyboardLayoutGuide.layoutFrame
        guard view.window != nil, !view.bounds.isEmpty, !guide.isEmpty else { return 0 }
        return max(0, view.bounds.height - view.safeAreaInsets.bottom - guide.minY)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(collectionView)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        let keyboardTracker = UIView()
        keyboardTracker.isHidden = true
        keyboardTracker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardTracker)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            keyboardTracker.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardTracker.widthAnchor.constraint(equalToConstant: 1),
            keyboardTracker.heightAnchor.constraint(equalToConstant: 1),
            keyboardTracker.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let size = view.bounds.size
        guard lastSize != .zero, size != lastSize, anchorAcrossLayout == nil, !collectionView.isScrollAnimating,
              !collectionView.isTracking, !collectionView.isDragging, !collectionView.isDecelerating
        else { return }
        anchorAcrossLayout = layout.rows.anchor(in: layout.viewport, passing: layout.isPassedOver)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // rows handed over before the list had a size were laid out in none,
        // and no offset was theirs: the list opens where it is told to
        if lastSize == .zero, view.bounds.size != .zero, !layout.rows.heights.isEmpty, anchorAcrossLayout == nil {
            let birth = anchorAtBirth()
            anchorAcrossLayout = birth
            if case .row = birth { layout.heldAnchor = birth }
        }
        lastSize = view.bounds.size
        if let anchor = anchorAcrossLayout {
            anchorAcrossLayout = nil
            if let wanted = layout.rows.offset(restoring: anchor, in: layout.viewport) {
                collectionView.contentOffset.y = wanted
            }
        }
        didLayoutBlock?()
    }
}

@MainActor struct ScrollEngineListView<Item: Identifiable & Equatable & ScrollEngineRow, CellContent: View>: UIViewControllerRepresentable {
    // required
    var items: [Item]
    var cellContent: (Item) -> CellContent

    // optional
    var isLoadingOlder: Bool = false
    /// On top of the device's safe area, which the list adds itself.
    var contentInsets: UIEdgeInsets = .zero
    var scrollCommand: ScrollEngineScrollCommand<Item.ID> = .none
    var scrollCommandToken: UInt64 = 0
    /// Another value: every row's height is to be measured again, the rows
    /// off screen included, whose cached heights would otherwise stand (a
    /// setting that draws the rows another way).
    var measureToken: UInt64 = 0
    var onReachedTop: () -> Void = {}
    var onIsAtBottomChanged: (Bool) -> Void = { _ in }
    /// Where a list made with its rows opens; nil is the newest row.
    var readerPlace: ScrollEngineReaderPlace<Item.ID>?
    var onReaderPlaceChanged: (ScrollEngineReaderPlace<Item.ID>?) -> Void = { _ in }
    /// the rows between the bars, told with the reader's place
    var onRowsShown: ([Item.ID]) -> Void = { _ in }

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
        context.coordinator.update()
    }
}

@MainActor final class ScrollEngineCoordinator<Item: Identifiable & Equatable & ScrollEngineRow, CellContent: View>: NSObject, UICollectionViewDelegate, UICollectionViewDataSource {
    typealias Props = ScrollEngineListView<Item, CellContent>

    var parent: Props

    private weak var controller: ScrollEngineController?
    /// The rows the list shows, and the width their heights are for.
    private var rendered: [Item] = []
    private var renderedWidth: CGFloat = 0
    // a window being resized changes the width every frame: the rows are measured again once it stops
    private var widthSettle: DispatchWorkItem?
    static var widthSettleDelay: TimeInterval { 0.15 }
    /// Every height measured so far, by row id: the row as it was measured
    /// and the width it was measured at. A row that comes back as it was
    /// (paged out and in, a reaction toggled off) is not measured again.
    private var heightCache: [Item.ID: CachedHeight] = [:]
    private struct CachedHeight {
        let item: Item
        let width: CGFloat
        let height: CGFloat
    }
    /// The mean measured height per estimate class.
    private var estimates: [Int: (total: CGFloat, count: Int)] = [:]
    private var pendingParent: Props?
    private var isDrainScheduled = false
    private var isApplyingUpdate = false
    private var lastAppliedScrollCommandToken: UInt64 = 0
    private var lastAppliedMeasureToken: UInt64 = 0
    private var hasTriggeredTopLoad = false
    /// The engine's animated scroll in progress, if any.
    private var scrollAnimation: ScrollEngineScrollAnimation?
    /// The content's end before live rows landed under a moving finger:
    /// the list follows them once the finger lets go, if it was still there.
    private var bottomBeforeLiveRows: CGFloat?
    private var lastPublishedAtBottom: Bool?
    private var isViewportPublicationScheduled = false
    private var lastPublishedPlace: ScrollEngineReaderPlace<Item.ID>??
    private var lastShownRows: [Item.ID] = []
    private var isPlacePublicationScheduled = false

    private let reuseIdentifier = "ScrollEngineHostingCell"

    init(parent: Props) {
        self.parent = parent
    }

    // MARK: - UIKit protocols conformance
    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        rendered.count
    }

    func numberOfSections(in _: UICollectionView) -> Int {
        1
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        // swiftlint:disable:next force_cast
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: reuseIdentifier, for: indexPath) as! ScrollEngineHostingCell
        guard let item = rendered[safe: indexPath.item] else {
            assertionFailure("cellForItem out of bounds: \(indexPath.item) / \(rendered.count)")
            cell.contentConfiguration = nil
            return cell
        }
        let resized = ScrollEngineRowResize { [weak self, weak cell] in
            guard let self, let cell else { return }
            rowResized(cell)
        }
        // The row's own identity: a reused cell draws row B with B's state,
        // not with the @State row A left in it.
        cell.contentConfiguration = UIHostingConfiguration {
            parent.cellContent(item)
                .id(item.id)
                .environment(\.scrollEngineRowResized, resized)
        }
        .margins(.all, 0)
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        publishViewportSignals()
        guard !rendered.isEmpty, !parent.isLoadingOlder, !isApplyingUpdate, !isAnimatingScroll else { return }
        if isInTopTriggerZone(scrollView) {
            guard !hasTriggeredTopLoad else { return }
            hasTriggeredTopLoad = true
            parent.onReachedTop()
            return
        }
        hasTriggeredTopLoad = false
    }

    /// UIKit's own animations (a tap on the status bar) end here.
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard !scrollView.isScrollAnimating else { return }
        publishViewportSignals()
        drainPendingUpdate()
    }

    /// A finger takes the list from an animation.
    func scrollViewWillBeginDragging(_: UIScrollView) {
        controller?.layout.heldAnchor = nil
        scrollAnimation?.cancel()
        scrollAnimation = nil
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        interactionEnded()
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) {
        interactionEnded()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        hasTriggeredTopLoad = true
        publishViewportSignals()
        guard !parent.isLoadingOlder else { return }
        parent.onReachedTop()
    }
}

// MARK: - Setup and updates
private extension ScrollEngineCoordinator {
    func attach(to controller: ScrollEngineController) {
        self.controller = controller
        let collectionView = controller.collectionView
        collectionView.register(ScrollEngineHostingCell.self, forCellWithReuseIdentifier: reuseIdentifier)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .interactive
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.automaticallyAdjustsScrollIndicatorInsets = true

        controller.layout.isUserScrolling = { [weak collectionView] in
            guard let collectionView else { return false }
            return collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
        }
        controller.layout.isAnimatingScroll = { [weak self] in
            self?.isAnimatingScroll ?? false
        }
        controller.layout.onMeasured = { [weak self] index, height in
            self?.remember(index: index, height: height)
            self?.publishReaderPlace()
        }
        controller.layout.isPassedOver = { [weak self] index in
            self?.rendered[safe: index]?.isPassedOver ?? false
        }
        controller.didLayoutBlock = { [weak self, weak controller] in
            self?.remeasureIfWidthChanged()
            if let controller { self?.applyInsetsIfNeeded(to: controller) }
        }
        controller.anchorAtBirth = { [weak self] in
            guard let self, let place = parent.readerPlace, let index = rendered.firstIndex(where: { $0.id == place.id }) else {
                return .bottom
            }
            return .row(index: index, offset: place.offset)
        }
        // Another type size: every height is to be measured again.
        collectionView.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { [weak self] (_: UICollectionView, _) in
            self?.remeasureEverything()
        }
    }

    var isUserScrolling: Bool {
        guard let collectionView = controller?.collectionView else { return false }
        return collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
    }

    var isAnimatingScroll: Bool {
        scrollAnimation != nil || controller?.collectionView.isScrollAnimating == true
    }

    /// An animated scroll owns the list until it ends: the rows it passes
    /// are measured on the way, and a batch update would land it elsewhere.
    var isBusy: Bool {
        isApplyingUpdate || isAnimatingScroll
    }

    func update() {
        guard let controller else { return }
        applyInsetsIfNeeded(to: controller)
        guard !isBusy else {
            pendingParent = parent
            drainWhenFree()
            return
        }
        // what was held is behind what is applied now
        pendingParent = nil
        applyItemsIfNeeded(to: controller)
        applyMeasureTokenIfNeeded()
        applyScrollCommandIfNeeded(to: controller)
        publishViewportSignals()
    }

    /// The rows drawn another way (`measureToken`): every height is to be
    /// measured again, as after another type size.
    func applyMeasureTokenIfNeeded() {
        guard parent.measureToken != lastAppliedMeasureToken else { return }
        lastAppliedMeasureToken = parent.measureToken
        remeasureEverything()
    }

    /// UIKit's own move of the offset (after an inset changed) ends without a word:
    /// what was held for it is looked at again until the list is free.
    func drainWhenFree() {
        guard !isDrainScheduled else { return }
        isDrainScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            isDrainScheduled = false
            guard pendingParent != nil else { return }
            if isBusy { drainWhenFree() } else { drainPendingUpdate() }
        }
    }

    func drainPendingUpdate() {
        guard let pendingParent, !isBusy else { return }
        self.pendingParent = nil
        parent = pendingParent
        update()
    }

    /// The bar or the composer is another height: the reader keeps their
    /// place under the one and over the other.
    func applyInsetsIfNeeded(to controller: ScrollEngineController) {
        let collectionView = controller.collectionView
        // the dismiss starts where the finger meets the composer, which rides on the keyboard
        collectionView.keyboardLayoutGuide.keyboardDismissPadding = parent.contentInsets.bottom
        var newInsets = parent.contentInsets
        newInsets.bottom += controller.keyboardOverlap
        guard collectionView.contentInset != newInsets else { return }
        let layout = controller.layout
        let scrolling = isUserScrolling
        let anchor = layout.rows.anchor(in: layout.viewport, allowBottom: !scrolling, passing: layout.isPassedOver)
        collectionView.contentInset = newInsets
        collectionView.scrollIndicatorInsets = newInsets
        // a short chat sits at the foot of the viewport, which the inset just moved
        layout.invalidateLayout()
        guard !scrolling, !rendered.isEmpty, let wanted = layout.rows.offset(restoring: anchor, in: layout.viewport) else { return }
        collectionView.contentOffset.y = wanted
    }

    func applyItemsIfNeeded(to controller: ScrollEngineController) {
        let items = parent.items
        guard !sameStorage(items, rendered) else { return }
        let diff = ScrollEngineDiff.compute(old: rendered, new: items)
        guard !diff.isEmpty else {
            rendered = items
            return
        }
        applyBatch(diff, items: items, to: controller)
    }

    /// Whether two arrays are one buffer: the usual update passes the same
    /// rows again, and comparing them row by row would be the cost.
    func sameStorage(_ lhs: [Item], _ rhs: [Item]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        if lhs.isEmpty { return true }
        return lhs.withUnsafeBufferPointer { left in
            rhs.withUnsafeBufferPointer { right in left.baseAddress == right.baseAddress }
        }
    }

    /// The rows changed: one batch update, with the reader landed where
    /// they were. A finger on the list is not fought: the rows above it
    /// keep their distance, the rows below come in under it.
    func applyBatch(_ diff: ScrollEngineDiff, items: [Item], to controller: ScrollEngineController) {
        let collectionView = controller.collectionView
        let layout = controller.layout
        let scrolling = isUserScrolling
        let viewport = layout.viewport
        let wasAtBottom = layout.rows.isAtBottom(viewport)
        let anchorBefore = layout.heldAnchor ?? layout.rows.anchor(in: viewport, allowBottom: !scrolling, passing: layout.isPassedOver)
        var anchorID: Item.ID?
        if case .row(let index, _) = anchorBefore, let row = rendered[safe: index] {
            anchorID = row.id
        }
        // The row under the top edge, to see whether rows came in above it.
        var topRow: (id: Item.ID, index: Int)?
        if case .row(let index, _) = layout.rows.anchor(in: viewport, allowBottom: false, passing: layout.isPassedOver), let row = rendered[safe: index] {
            topRow = (row.id, index)
        }
        let inserted = diff.inserts.map { estimate(for: items[$0]) }
        if scrolling, wasAtBottom, diff.isAppendOnly, bottomBeforeLiveRows == nil {
            bottomBeforeLiveRows = layout.rows.bottomOffset(in: viewport)
        }

        isApplyingUpdate = true
        UIView.performWithoutAnimation {
            collectionView.performBatchUpdates {
                rendered = items
                layout.rows.apply(diff, inserted: inserted)
                var anchor = anchorBefore
                if case .row(_, let offset) = anchorBefore {
                    if let anchorID, let index = items.firstIndex(where: { $0.id == anchorID }) {
                        anchor = .row(index: index, offset: offset)
                    } else {
                        // The row read is gone (the window was replaced): the newest row it is.
                        anchor = .bottom
                    }
                }
                layout.pendingAnchor = anchor
                layout.clampsAnchor = !scrolling
                if layout.heldAnchor != nil {
                    if case .row = anchor { layout.heldAnchor = anchor } else { layout.heldAnchor = nil }
                }
                collectionView.deleteItems(at: diff.deletes.map { IndexPath(item: $0, section: 0) })
                collectionView.insertItems(at: diff.inserts.map { IndexPath(item: $0, section: 0) })
            }
            if !diff.reconfigures.isEmpty {
                let indexPaths = diff.reconfigures.map { IndexPath(item: $0, section: 0) }
                collectionView.reconfigureItems(at: indexPaths)
                measureReconfigured(indexPaths, in: controller)
            }
        }
        isApplyingUpdate = false

        // A page that did not fill the room above: the next one.
        if let topRow, let index = items.firstIndex(where: { $0.id == topRow.id }), index > topRow.index,
           !parent.isLoadingOlder, isInTopTriggerZone(collectionView) {
            hasTriggeredTopLoad = true
            parent.onReachedTop()
        }
    }

    /// The rows reconfigured are measured again: UIKit asks a cell for its
    /// size when it comes on screen, not when its content changes under
    /// it, and the pending reconfigure lands after its own sizing pass.
    /// The ones on screen are asked now, through the layout's own
    /// invalidation so the reader stays put as the row grows or shrinks;
    /// the others when they show.
    func measureReconfigured(_ indexPaths: [IndexPath], in controller: ScrollEngineController) {
        let collectionView = controller.collectionView
        let layout = controller.layout
        collectionView.layoutIfNeeded()
        for indexPath in indexPaths {
            guard let cell = collectionView.cellForItem(at: indexPath),
                  let original = layout.layoutAttributesForItem(at: indexPath) as? ScrollEngineLayoutAttributes
            else {
                layout.rows.invalidateMeasurement(at: indexPath.item)
                continue
            }
            original.needsMeasure = true
            let preferred = cell.preferredLayoutAttributesFitting(original)
            if layout.shouldInvalidateLayout(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original) {
                layout.invalidateLayout(with: layout.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original))
            } else {
                remember(index: indexPath.item, height: preferred.size.height)
            }
        }
    }

    /// A row's content changed its height under the same data
    /// (`ScrollEngineRowResize`): measured again once SwiftUI has laid it
    /// out, the reader kept in place as for any measured row. During a
    /// batch update or an animated scroll it waits to be measured as it
    /// shows, an estimate again.
    func rowResized(_ cell: UICollectionViewCell) {
        DispatchQueue.main.async { [weak self, weak cell] in
            guard let self, let cell, let controller,
                  let indexPath = controller.collectionView.indexPath(for: cell)
            else { return }
            if isBusy {
                controller.layout.rows.invalidateMeasurement(at: indexPath.item)
                return
            }
            measureReconfigured([indexPath], in: controller)
        }
    }

    /// A row's height before its cell measures it: the one measured for
    /// this very row at this width, else the mean of its class so far.
    func estimate(for item: Item) -> (height: CGFloat, measured: Bool) {
        if let cached = heightCache[item.id], cached.width == renderedWidth, cached.item == item {
            return (cached.height, true)
        }
        if let mean = estimates[item.estimateClass] {
            return (mean.total / CGFloat(mean.count), false)
        }
        return (60, false)
    }

    func remember(index: Int, height: CGFloat) {
        guard let item = rendered[safe: index] else { return }
        if heightCache[item.id] == nil, heightCache.count >= rendered.count + 2000 {
            // Rows paged out long ago: the cache keeps the rows with their heights.
            let kept = Set(rendered.map(\.id))
            heightCache = heightCache.filter { kept.contains($0.key) }
        }
        heightCache[item.id] = CachedHeight(item: item, width: controller?.collectionView.bounds.width ?? renderedWidth, height: height)
        let mean = estimates[item.estimateClass] ?? (0, 0)
        estimates[item.estimateClass] = (mean.total + height, mean.count + 1)
    }

    /// The list is another width than the rows were measured at (its first
    /// real one, a resized window): the rows measured at this width before
    /// are known, the rest are read again as they show.
    func remeasureIfWidthChanged() {
        guard let controller else { return }
        let width = controller.collectionView.bounds.width
        guard width != renderedWidth else {
            widthSettle?.cancel()
            widthSettle = nil
            return
        }
        // the first width, and a rotation (laid out inside its animation), at once
        guard renderedWidth > 0, !rendered.isEmpty, UIView.inheritedAnimationDuration == 0 else {
            takeWidth(width, in: controller)
            return
        }
        widthSettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            guard let self, let controller = self.controller else { return }
            widthSettle = nil
            let width = controller.collectionView.bounds.width
            guard width != renderedWidth else { return }
            takeWidth(width, in: controller)
        }
        widthSettle = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.widthSettleDelay, execute: settle)
    }

    private func takeWidth(_ width: CGFloat, in controller: ScrollEngineController) {
        widthSettle?.cancel()
        widthSettle = nil
        renderedWidth = width
        guard !rendered.isEmpty else { return }
        reloadRows(controller)
    }

    func remeasureEverything() {
        guard let controller else { return }
        heightCache.removeAll()
        estimates.removeAll()
        guard !rendered.isEmpty else { return }
        reloadRows(controller)
    }

    /// Every row's height from the cache or kept as an estimate, and the
    /// cells on screen made again: each measures itself as it is laid out,
    /// moving the offset so the reader stays put.
    func reloadRows(_ controller: ScrollEngineController) {
        let layout = controller.layout
        var heights: [CGFloat] = []
        var measured: [Bool] = []
        heights.reserveCapacity(rendered.count)
        measured.reserveCapacity(rendered.count)
        for (index, item) in rendered.enumerated() {
            if let cached = heightCache[item.id], cached.width == renderedWidth, cached.item == item {
                heights.append(cached.height)
                measured.append(true)
            } else {
                heights.append(index < layout.rows.count ? layout.rows.heights[index] : estimate(for: item).height)
                measured.append(false)
            }
        }
        layout.rows.replace(heights: heights, measured: measured)
        controller.collectionView.reloadData()
    }
}

// MARK: - Scroll commands
private extension ScrollEngineCoordinator {
    func applyScrollCommandIfNeeded(to controller: ScrollEngineController) {
        guard lastAppliedScrollCommandToken != parent.scrollCommandToken else { return }
        lastAppliedScrollCommandToken = parent.scrollCommandToken
        controller.layout.heldAnchor = nil

        switch parent.scrollCommand {
        case .none:
            break

        case .scrollToBottom(let animated):
            scrollToBottom(controller, animated: animated)

        case .scrollToItem(let id, let position, let animated):
            scrollToItem(controller, id: id, position: position, animated: animated)
        }
    }

    func scrollToBottom(_ controller: ScrollEngineController, animated: Bool) {
        guard !rendered.isEmpty else { return }
        scroll(to: { layout in layout.rows.bottomOffset(in: layout.viewport) }, animated: animated)
    }

    func scrollToItem(_ controller: ScrollEngineController, id: Item.ID, position: ScrollEngineScrollPosition, animated: Bool) {
        guard rendered.contains(where: { $0.id == id }) else { return }
        scroll(to: { [weak self] layout in
            guard let self, let index = self.rendered.firstIndex(where: { $0.id == id }) else { return nil }
            return self.offset(showing: index, at: position, in: layout)
        }, animated: animated)
    }

    /// Go where `wanted` says, animated or at once, and settle there. The
    /// rows between are estimates until passed, so `wanted` is asked again
    /// as they are measured.
    func scroll(to wanted: @escaping (ScrollEngineLayout) -> CGFloat?, animated: Bool) {
        guard let controller else { return }
        let collectionView = controller.collectionView
        let layout = controller.layout
        scrollAnimation?.cancel()
        scrollAnimation = nil
        // A fling still running would fight it.
        if collectionView.isDecelerating {
            collectionView.stopScrollingAndZooming()
        }
        guard animated, let end = wanted(layout), abs(end - collectionView.contentOffset.y) > 0.5 else {
            settle(wanted)
            publishViewportSignals()
            return
        }
        scrollAnimation = ScrollEngineScrollAnimation(
            from: collectionView.contentOffset.y,
            to: end,
            target: { [weak layout] in layout.map(wanted) ?? nil },
            step: { [weak collectionView] offset in collectionView?.contentOffset.y = offset },
            completion: { [weak self] in
                guard let self else { return }
                self.scrollAnimation = nil
                self.settle(wanted)
                self.publishViewportSignals()
                self.drainPendingUpdate()
            }
        )
    }

    /// Land where `wanted` says, reading the rows that come into view on
    /// the way until nothing moves: a row measured as it shows moves the
    /// ones below it.
    func settle(_ wanted: (ScrollEngineLayout) -> CGFloat?) {
        guard let controller else { return }
        let collectionView = controller.collectionView
        for _ in 0 ..< 4 {
            guard let offset = wanted(controller.layout), abs(collectionView.contentOffset.y - offset) > 0.5 else { return }
            collectionView.contentOffset.y = offset
            collectionView.layoutIfNeeded()
        }
    }

    /// The offset that shows row `index` at `position`, within the content.
    func offset(showing index: Int, at position: ScrollEngineScrollPosition, in layout: ScrollEngineLayout) -> CGFloat? {
        guard index < layout.rows.count else { return nil }
        let viewport = layout.viewport
        let frame = layout.rows.frame(at: index, in: viewport)
        let wanted: CGFloat = switch position {
        case .top: frame.minY - viewport.insetTop
        case .center: frame.midY - viewport.insetTop - viewport.visibleHeight / 2
        case .bottom: frame.maxY - viewport.height + viewport.insetBottom
        }
        return min(max(wanted, viewport.minOffset), layout.rows.bottomOffset(in: viewport))
    }
}

// MARK: - Viewport
private extension ScrollEngineCoordinator {
    /// The finger let go: live rows that landed under it are followed when
    /// the reader was at the end and stayed there.
    func interactionEnded() {
        defer { publishViewportSignals() }
        guard let controller else { return }
        if let bottom = bottomBeforeLiveRows {
            bottomBeforeLiveRows = nil
            let viewport = controller.layout.viewport
            if viewport.offsetY >= bottom - ScrollEngineRows.bottomTolerance, !controller.layout.rows.isAtBottom(viewport) {
                scroll(to: { layout in layout.rows.bottomOffset(in: layout.viewport) }, animated: true)
                return
            }
        }
        drainPendingUpdate()
    }

    func isInTopTriggerZone(_ scrollView: UIScrollView) -> Bool {
        let topThreshold = -scrollView.adjustedContentInset.top + 40
        return scrollView.contentOffset.y <= topThreshold
    }

    /// Whether the list is at its newest row, told once per turn and only
    /// when it changed.
    /// Where the reader is, told once a turn of the main loop at most and
    /// only when it changed; not before the list has a size, nor once it
    /// is off the window, when its offset is nobody's place.
    func publishReaderPlace() {
        guard !isPlacePublicationScheduled else { return }
        isPlacePublicationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isPlacePublicationScheduled = false
            guard let controller, controller.isLaidOut, controller.collectionView.window != nil, !rendered.isEmpty else { return }
            let layout = controller.layout
            var place: ScrollEngineReaderPlace<Item.ID>?
            // at the end too the place is the row read last: the rows that come while away go under it
            if case .row(let index, let offset) = layout.rows.anchor(in: layout.viewport, allowBottom: false, passing: layout.isPassedOver),
               let row = rendered[safe: index] {
                place = ScrollEngineReaderPlace(id: row.id, offset: offset)
            }
            let viewport = layout.viewport
            // a row still at its estimate may stand where it will not: the rows from the first one end there
            let inView = layout.rows.indices(in: CGRect(x: 0, y: viewport.visibleTop, width: 1, height: viewport.visibleHeight), viewport: viewport)
            let shown = inView
                .prefix { layout.rows.measured[safe: $0] == true }
                .compactMap { rendered[safe: $0]?.id }
            // the opening has landed once every row in view is measured: from here the end is the end again
            if layout.heldAnchor != nil, !inView.isEmpty, shown.count == inView.count {
                layout.heldAnchor = nil
            }
            if shown != lastShownRows {
                lastShownRows = shown
                parent.onRowsShown(shown)
            }
            guard lastPublishedPlace != .some(place) else { return }
            lastPublishedPlace = .some(place)
            parent.onReaderPlaceChanged(place)
        }
    }

    func publishViewportSignals() {
        guard let controller else { return }
        publishReaderPlace()
        let atBottom = controller.layout.rows.isAtBottom(controller.layout.viewport)
        guard atBottom != lastPublishedAtBottom else { return }
        lastPublishedAtBottom = atBottom
        guard !isViewportPublicationScheduled else { return }
        isViewportPublicationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isViewportPublicationScheduled = false
            if let atBottom = self.lastPublishedAtBottom {
                self.parent.onIsAtBottomChanged(atBottom)
            }
        }
    }
}

/// An animated scroll of the engine's own. UIKit's stops without a word
/// when the content changes under it, and the rows passed on the way are
/// measured as they show; this one asks where it is going every frame, so
/// it follows the end or the row as they move, and always says when it is
/// done.
@MainActor private final class ScrollEngineScrollAnimation: NSObject {
    private var displayLink: CADisplayLink?
    private let start: CGFloat
    private let duration: CFTimeInterval
    private var startTime: CFTimeInterval = 0
    private let target: () -> CGFloat?
    private let step: (CGFloat) -> Void
    private let completion: () -> Void

    init(from start: CGFloat, to end: CGFloat, target: @escaping () -> CGFloat?, step: @escaping (CGFloat) -> Void, completion: @escaping () -> Void) {
        self.start = start
        // As long as UIKit's, a little longer for a long way.
        duration = min(0.6, 0.3 + Double(abs(end - start)) / 6000)
        self.target = target
        self.step = step
        self.completion = completion
        super.init()
        let displayLink = CADisplayLink(target: self, selector: #selector(tick(_:)))
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    @objc private func tick(_ link: CADisplayLink) {
        if startTime == 0 { startTime = link.timestamp }
        let time = min(1, (link.timestamp - startTime) / duration)
        let eased = 1 - pow(1 - time, 3)
        guard let wanted = target() else {
            finish()
            return
        }
        step(start + (wanted - start) * eased)
        if time >= 1 { finish() }
    }

    func cancel() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func finish() {
        cancel()
        completion()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}
