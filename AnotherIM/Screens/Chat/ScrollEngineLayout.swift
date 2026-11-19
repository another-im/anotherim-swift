import SwiftUI
import UIKit

/// A row's attributes, with whether its cell still has to measure it: a
/// row the layout already knows the height of is not measured again when
/// its cell is laid out, which UIKit would otherwise do on every pass.
final class ScrollEngineLayoutAttributes: UICollectionViewLayoutAttributes {
    /// Plain data, set by the layout on the main thread; nonisolated so the
    /// nonisolated `copy(with:)` and `isEqual(_:)` UIKit calls may read it.
    nonisolated(unsafe) var needsMeasure = false

    override func copy(with zone: NSZone? = nil) -> Any {
        // swiftlint:disable:next force_cast
        let copy = super.copy(with: zone) as! ScrollEngineLayoutAttributes
        copy.needsMeasure = needsMeasure
        return copy
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ScrollEngineLayoutAttributes, other.needsMeasure == needsMeasure else { return false }
        return super.isEqual(object)
    }
}

/// The chat list's layout: one column of full-width rows, top to bottom,
/// over `ScrollEngineRows`. Rows are estimated until their cells measure
/// them, and every change of a height or of the rows keeps the reader
/// where they were: at the bottom when they were there, else on the row
/// under the top edge (`ScrollEngineAnchor`).
///
/// The coordinator changes `rows` inside its batch updates and names the
/// anchor to land on (`pendingAnchor`); the layout answers it from
/// `targetContentOffset(forProposedContentOffset:)`. A measured height
/// moves the offset through the invalidation context, so a row growing
/// above the reader does not push the rows they read.
final class ScrollEngineLayout: UICollectionViewLayout {
    var rows = ScrollEngineRows()
    /// Where to put the reader once the batch update in progress is laid
    /// out; `clampsAnchor` false keeps the offset as the finger set it
    /// (a drag past the ends is not fought).
    var pendingAnchor: ScrollEngineAnchor?
    var clampsAnchor = true
    /// The row a list made anew opened on, kept while the rows in view are
    /// measured or until the reader moves: rows still at their estimate under it
    /// would otherwise make it look like the end, and the end would be kept.
    var heldAnchor: ScrollEngineAnchor?
    /// A row's cell measured it: the row and its height, for the cache.
    var onMeasured: ((Int, CGFloat) -> Void)?
    /// The width the rows' heights are for; another width measures again.
    private(set) var measuredWidth: CGFloat = 0
    /// Whether the list is being moved by a finger or its momentum, told
    /// by the coordinator (the delegate hears it; the layout does not).
    var isUserScrolling: () -> Bool = { false }
    /// Whether a row is one the reader does not read (a day separator).
    var isPassedOver: (Int) -> Bool = { _ in false }
    /// Whether an animated scroll is under way (the coordinator's, or UIKit's).
    var isAnimatingScroll: () -> Bool = { false }
    /// The size the rows were last laid out in, for a bounds change.
    private var laidOutSize: CGSize = .zero

    override static var layoutAttributesClass: AnyClass { ScrollEngineLayoutAttributes.self }

    var viewport: ScrollEngineViewport {
        guard let collectionView else { return ScrollEngineViewport(offsetY: 0, height: 0, insetTop: 0, insetBottom: 0) }
        return ScrollEngineViewport(
            offsetY: collectionView.contentOffset.y,
            height: collectionView.bounds.height,
            insetTop: collectionView.adjustedContentInset.top,
            insetBottom: collectionView.adjustedContentInset.bottom
        )
    }

    private var width: CGFloat {
        collectionView?.bounds.width ?? 0
    }

    // MARK: Layout

    override func prepare() {
        super.prepare()
        measuredWidth = width
        laidOutSize = collectionView?.bounds.size ?? .zero
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: width, height: rows.contentHeight(in: viewport))
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        let viewport = self.viewport
        return rows.indices(in: rect, viewport: viewport).map { attributes(at: $0, viewport: viewport) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard indexPath.item >= 0, indexPath.item < rows.count else { return nil }
        return attributes(at: indexPath.item, viewport: viewport)
    }

    private func attributes(at index: Int, viewport: ScrollEngineViewport) -> ScrollEngineLayoutAttributes {
        let attributes = ScrollEngineLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
        var frame = rows.frame(at: index, in: viewport)
        frame.size.width = width
        attributes.frame = frame
        attributes.needsMeasure = !rows.measured[index]
        return attributes
    }

    // MARK: Self-sizing

    override func shouldInvalidateLayout(
        forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
        withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes
    ) -> Bool {
        let index = preferredAttributes.indexPath.item
        guard index >= 0, index < rows.count else { return false }
        return !rows.measured[index] || abs(preferredAttributes.size.height - rows.heights[index]) >= 0.5
    }

    override func invalidationContext(
        forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
        withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferredAttributes, withOriginalAttributes: originalAttributes)
        let index = preferredAttributes.indexPath.item
        guard index >= 0, index < rows.count else { return context }
        let viewport = self.viewport
        let heightBefore = rows.contentHeight(in: viewport)
        let scrolling = isUserScrolling()
        var anchor = heldAnchor ?? rows.anchor(in: viewport, allowBottom: !scrolling, passing: isPassedOver)
        let delta = rows.setHeight(ceil(preferredAttributes.size.height), at: index)
        if heldAnchor == nil, case .row(let anchorIndex, let offset) = anchor, anchorIndex == index, offset < 0 {
            // The row under the top edge, cut by it, grew: its bottom stays
            // where it is (it is scrolling in from above), so its top moves up.
            anchor = .row(index: index, offset: offset - delta)
        }
        context.contentSizeAdjustment = CGSize(width: 0, height: rows.contentHeight(in: viewport) - heightBefore)
        // An animated scroll is on its way somewhere: the rows it passes
        // are measured without moving it; the coordinator lands it when
        // it ends.
        if !isAnimatingScroll(), let wanted = rows.offset(restoring: anchor, in: viewport, clamped: !scrolling) {
            context.contentOffsetAdjustment = CGPoint(x: 0, y: wanted - viewport.offsetY)
        }
        onMeasured?(index, rows.heights[index])
        return context
    }

    // MARK: Bounds changes

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        laidOutSize != newBounds.size
    }

    /// The viewport is another size (the keyboard, a rotation): the rows
    /// keep their heights as estimates when the width changed, and the
    /// coordinator reads them again. The reader's place across it is the
    /// controller's (`ScrollEngineController`): UIKit clamps the offset to
    /// the new size on its own, so an adjustment here would be counted twice.
    override func invalidationContext(forBoundsChange newBounds: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if newBounds.width != laidOutSize.width {
            rows.invalidateMeasurements()
        }
        laidOutSize = newBounds.size
        return context
    }

    // MARK: Batch updates

    override func targetContentOffset(forProposedContentOffset proposedContentOffset: CGPoint) -> CGPoint {
        guard let pendingAnchor, let wanted = rows.offset(restoring: pendingAnchor, in: viewport, clamped: clampsAnchor) else {
            return proposedContentOffset
        }
        return CGPoint(x: proposedContentOffset.x, y: wanted)
    }

    override func finalizeCollectionViewUpdates() {
        pendingAnchor = nil
        super.finalizeCollectionViewUpdates()
    }

    /// Rows come in where they are: no fade, no slide.
    override func initialLayoutAttributesForAppearingItem(at itemIndexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        layoutAttributesForItem(at: itemIndexPath)
    }

    /// Rows leave at once.
    override func finalLayoutAttributesForDisappearingItem(at itemIndexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        nil
    }
}

// MARK: - Self sizing cell
/// A cell hosting a SwiftUI row (`UIHostingConfiguration`), measured at the
/// list's width when the layout does not know its height yet.
@MainActor final class ScrollEngineHostingCell: UICollectionViewCell {
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        guard let attributes = layoutAttributes as? ScrollEngineLayoutAttributes, attributes.needsMeasure else {
            return layoutAttributes
        }
        // swiftlint:disable:next force_cast
        let fitted = attributes.copy() as! ScrollEngineLayoutAttributes
        let width = layoutAttributes.size.width
        let fittedSize = contentView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        fitted.size = CGSize(width: width, height: ceil(fittedSize.height))
        fitted.needsMeasure = false
        return fitted
    }
}
