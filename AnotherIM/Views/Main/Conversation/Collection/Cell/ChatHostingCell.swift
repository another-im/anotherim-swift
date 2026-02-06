import SwiftUI

final class ChatHostingCell: UICollectionViewCell {
    static let reuseIdentifier = String(describing: ChatHostingCell.self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = false
        clipsToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        contentConfiguration = nil
        backgroundConfiguration = .clear()
    }

    func host<Content: View>(@ViewBuilder _ content: () -> Content) {
        contentConfiguration = UIHostingConfiguration {
            content()
        }
        .margins(.all, 0)

        backgroundConfiguration = .clear()
    }

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        guard let chatAttrs = layoutAttributes as? ChatLayoutAttributes else {
            return super.preferredLayoutAttributesFitting(layoutAttributes)
        }

        let out = chatAttrs.typedCopy()
        let targetWidth = chatAttrs.size.width > 0 ? chatAttrs.size.width : chatAttrs.layoutFrame.width
        out.size.width = targetWidth

        let targetSize = CGSize(width: targetWidth, height: UIView.layoutFittingCompressedSize.height)
        let fittedSize = contentView.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )

        out.size.height = ceil(fittedSize.height)

        out.alignment = chatAttrs.alignment
        out.pinningType = chatAttrs.pinningType
        out.interItemSpacing = chatAttrs.interItemSpacing
        out.additionalInsets = chatAttrs.additionalInsets
        out.viewSize = chatAttrs.viewSize
        out.adjustedContentInsets = chatAttrs.adjustedContentInsets
        out.visibleBoundsSize = chatAttrs.visibleBoundsSize
        out.layoutFrame = chatAttrs.layoutFrame

        return out
    }
}
