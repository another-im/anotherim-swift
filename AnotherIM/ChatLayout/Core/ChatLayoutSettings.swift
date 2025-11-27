import UIKit

struct ChatLayoutSettings: Equatable, Sendable {
    var estimatedItemSize: CGSize?

    var interItemSpacing: CGFloat = 0
    
    var interSectionSpacing: CGFloat = 0

    var additionalInsets: UIEdgeInsets = .zero
}
