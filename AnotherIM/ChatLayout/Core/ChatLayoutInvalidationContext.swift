import UIKit

/// Custom implementation of `UICollectionViewLayoutInvalidationContext`
public final class ChatLayoutInvalidationContext: UICollectionViewLayoutInvalidationContext {
    /// Indicates whether to recompute the positions and sizes of the items based on the current
    /// collection view and delegate layout metrics.
    public var invalidateLayoutMetrics = true
    public var invalidatePinning = false
}
