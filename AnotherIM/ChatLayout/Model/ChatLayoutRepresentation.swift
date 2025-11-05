import UIKit

/// This protocol exists only to serve an ability to unit test `ChatStateController`.
@MainActor
protocol ChatLayoutRepresentation: AnyObject, Sendable {
    var settings: ChatLayoutSettings { get }

    var viewSize: CGSize { get }

    var visibleBounds: CGRect { get }

    var layoutFrame: CGRect { get }

    var adjustedContentInset: UIEdgeInsets { get }

    var keepContentOffsetAtBottomOnBatchUpdates: Bool { get }

    var keepContentAtBottomOfVisibleArea: Bool { get }

    var processOnlyVisibleItemsOnAnimatedBatchUpdates: Bool { get }

    func numberOfItems(in section: Int) -> Int

    func configuration(for element: ChatItemKind, at indexPath: IndexPath) -> ChatItemModel.Configuration

    func shouldPresentHeader(at sectionIndex: Int) -> Bool

    func shouldPresentFooter(at sectionIndex: Int) -> Bool

    func interSectionSpacing(at sectionIndex: Int) -> CGFloat
}
