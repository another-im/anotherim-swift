import UIKit

/// Custom implementation of `UICollectionViewLayoutAttributes`
final class ChatLayoutAttributes: UICollectionViewLayoutAttributes {
    /// Alignment of the current item. Can be changed within `UICollectionViewCell.preferredLayoutAttributesFitting(...)`
    var alignment: ChatItemAlignment = .fullWidth

    /// Pinning behavour of the current item.
    var pinningType: ChatItemPinningType?

    /// Inter item spacing. Can be changed within `UICollectionViewCell.preferredLayoutAttributesFitting(...)`
    var interItemSpacing: CGFloat = 0

    /// `ChatCollectionViewLayout`s additional insets setup using `ChatLayoutSettings`. Added for convenience.
    var additionalInsets: UIEdgeInsets = .zero

    /// `UICollectionView`s frame size. Added for convenience.
    var viewSize: CGSize = .zero

    /// `UICollectionView`s adjusted content insets. Added for convenience.
    var adjustedContentInsets: UIEdgeInsets = .zero

    /// `ChatCollectionViewLayout`s visible bounds size excluding `adjustedContentInsets`. Added for convenience.
    var visibleBoundsSize: CGSize = .zero

    /// `ChatCollectionViewLayout`s visible bounds size excluding `adjustedContentInsets` and `additionalInsets`. Added for convenience.
    var layoutFrame: CGRect = .zero

    var kind: ChatItemKind {
        switch (representedElementCategory, representedElementKind) {
        case (.cell, nil):
            .cell

        case (.supplementaryView, .some(UICollectionView.elementKindSectionHeader)):
            .header

        case (.supplementaryView, .some(UICollectionView.elementKindSectionFooter)):
            .footer

        default:
            preconditionFailure("Unsupported element kind.")
        }
    }

    // MARK: - Constructors

    convenience init(kind: ChatItemKind, indexPath: IndexPath = IndexPath(item: 0, section: 0)) {
        switch kind {
        case .cell:
            self.init(forCellWith: indexPath)

        case .header:
            self.init(forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, with: indexPath)
            
        case .footer:
            self.init(forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter, with: indexPath)
        }
    }

    convenience init(indexPath: IndexPath = IndexPath(item: 0, section: 0)) {
        self.init(forCellWith: indexPath)
    }

    // MARK: - Overrided Methods

    /// Returns an exact copy of `ChatLayoutAttributes`.
    override func copy(with zone: NSZone? = nil) -> Any {
        guard let copy = super.copy(with: zone) as? ChatLayoutAttributes else { return super.copy(with: zone) }

        copy.viewSize = viewSize
        copy.alignment = alignment
        copy.interItemSpacing = interItemSpacing
        copy.layoutFrame = layoutFrame
        copy.additionalInsets = additionalInsets
        copy.visibleBoundsSize = visibleBoundsSize
        copy.adjustedContentInsets = adjustedContentInsets
        copy.pinningType = pinningType

        return copy
    }

    /// Returns a Boolean value indicating whether two `ChatLayoutAttributes` are considered equal.
    override func isEqual(_ object: Any?) -> Bool {
        let chatLayoutAttributes = (object as? ChatLayoutAttributes)
        // isEqual inherits from ObjC and is not isolated.
        // ChatLayoutAttributes is MainActor isolated; in theory it **cannot** be used outside of the main actor.
        // If isEqual is called outside of the main actor, we’ll crash, which is good, because it would be unsafe anyway.
        // (One possible example would be to have a collection type that would do things on the background and compare two ChatLayoutAttributes,
        // but as stated above, that would be unsafe, so it’s good to crash if that happens.)
        return MainActor.assumeIsolated {
            super.isEqual(chatLayoutAttributes)
                && pinningType == chatLayoutAttributes?.pinningType
                && alignment == chatLayoutAttributes?.alignment
                && interItemSpacing == chatLayoutAttributes?.interItemSpacing
        }
    }

    // MARK: - Typed Copy

    func typedCopy() -> ChatLayoutAttributes {
        guard let typedCopy = copy() as? ChatLayoutAttributes else {
            fatalError("Internal inconsistency.")
        }
        return typedCopy
    }
}
