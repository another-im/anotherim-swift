import UIKit

struct ChatLayoutSettings: Equatable, Sendable {
    enum PinneableItems: Equatable, Sendable {
        case supplementaryViews
        case cells
    }

    var estimatedItemSize: CGSize?

    var interItemSpacing: CGFloat = 0
    
    var interSectionSpacing: CGFloat = 0

    var additionalInsets: UIEdgeInsets = .zero

    var pinnableItems: PinneableItems = .supplementaryViews
}
