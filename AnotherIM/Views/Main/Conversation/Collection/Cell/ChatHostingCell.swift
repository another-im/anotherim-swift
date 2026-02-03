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

        let attrsCopy = chatAttrs.typedCopy()
        let fitted = super.preferredLayoutAttributesFitting(attrsCopy)

        if let fittedChat = fitted as? ChatLayoutAttributes {
            fittedChat.alignment = chatAttrs.alignment
            fittedChat.pinningType = chatAttrs.pinningType
            fittedChat.interItemSpacing = chatAttrs.interItemSpacing
            fittedChat.additionalInsets = chatAttrs.additionalInsets
            fittedChat.viewSize = chatAttrs.viewSize
            fittedChat.adjustedContentInsets = chatAttrs.adjustedContentInsets
            fittedChat.visibleBoundsSize = chatAttrs.visibleBoundsSize
            fittedChat.layoutFrame = chatAttrs.layoutFrame
            return fittedChat
        }

        let out = chatAttrs.typedCopy()
        out.size = fitted.size
        
        return out
    }
}
