import UIKit

@MainActor
protocol SwipeNotifierDelegate: AnyObject {
    var swipeCompletionRate: CGFloat { get set }
}

@MainActor
final class SwipeNotifier {
    private var delegates = NSHashTable<AnyObject>.weakObjects()

    private(set) var swipeCompletionRate: CGFloat = 0

    func add(delegate: SwipeNotifierDelegate) {
        delegates.add(delegate)
    }

    func setSwipeCompletionRate(_ swipeCompletionRate: CGFloat) {
        self.swipeCompletionRate = swipeCompletionRate
        delegates.allObjects.compactMap { $0 as? SwipeNotifierDelegate }.forEach { $0.swipeCompletionRate = swipeCompletionRate }
    }
}
