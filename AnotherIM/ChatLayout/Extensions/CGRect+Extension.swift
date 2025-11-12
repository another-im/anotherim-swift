import UIKit

extension CGRect {
    var higherPoint: CGPoint {
        origin
    }

    var lowerPoint: CGPoint {
        CGPoint(x: origin.x + size.width, y: origin.y + size.height)
    }

    var centerPoint: CGPoint {
        CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }

    mutating func offsettingBy(diffX: CGFloat, diffY: CGFloat) {
        origin.x += diffX
        origin.y += diffY
    }
}
