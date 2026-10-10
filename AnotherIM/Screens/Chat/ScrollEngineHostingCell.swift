import SwiftUI
import UIKit

// MARK: - Self sizing cell
@MainActor final class ScrollEngineHostingCell: UICollectionViewCell {
    weak var collectionView: UICollectionView?

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // swiftlint:disable:next force_cast
        let fittedAttributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes

        setNeedsLayout()
        layoutIfNeeded()

        let availableWidth = collectionView?.bounds.width ?? layoutAttributes.size.width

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
