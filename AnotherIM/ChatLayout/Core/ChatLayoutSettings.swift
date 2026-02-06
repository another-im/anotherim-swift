import UIKit

struct ChatLayoutSettings: Equatable, Sendable {
    enum PinnableItems: Equatable, Sendable {
        case cells
    }

    var estimatedItemSize: CGSize?

    var interItemSpacing: CGFloat = 0
    
    var interSectionSpacing: CGFloat = 0

    var additionalInsets: UIEdgeInsets = .zero

    var pinnableItems: PinnableItems = .cells
}
