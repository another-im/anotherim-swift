import UIKit

/// Represents the point in time when `ChatCollectionViewLayout` asks about layout attributes modification.
enum InitialAttributesRequestType: Hashable {
    /// `UICollectionView` initially asks about the layout of an item.
    case initial

    /// An item is being invalidated.
    case invalidation
}

/// `ChatCollectionViewLayout` delegate
@MainActor
protocol ChatLayoutDelegate: AnyObject {
    /// `ChatCollectionViewLayout` will call this method to ask if it should present the header in the current layout.
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - sectionIndex: Index of the section.
    /// - Returns: `Bool`.
    func shouldPresentHeader(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool

    /// `ChatCollectionViewLayout` will call this method to ask if it should present the footer in the current layout.
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - sectionIndex: Index of the section.
    /// - Returns: `Bool`.
    func shouldPresentFooter(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool

    /// `ChatCollectionViewLayout` will call this method to ask if it should pin (stick) the header to the visible bounds in the current layout.
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - sectionIndex: Index of the section.
    /// - Returns: `Bool`.
    ///
    /// **NB:** This method will be called only if the `ChatLayoutSettings.pinnableItems` is set to `.supplementaryViews`
    func shouldPinHeaderToVisibleBounds(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool

    /// `ChatCollectionViewLayout` will call this method to ask if it should pin (stick) the footer to the visible bounds in the current layout.
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - sectionIndex: Index of the section.
    /// - Returns: `Bool`.
    ///
    /// **NB:** This method will be called only if the `ChatLayoutSettings.pinnableItems` is set to `.supplementaryViews`
    func shouldPinFooterToVisibleBounds(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool

    /// `ChatCollectionViewLayout` will call this method to ask if it should pin (stick) the cell to the visible bounds in the current layout.
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - indexPath: Index path of the cell.
    /// - Returns: `ChatItemPinningType` to configure pinning behaviour or `nil` if pinning is not required.
    ///
    /// **NB:** This method will be called only if the `ChatLayoutSettings.pinnableItems` is set to `.cells`
    func pinningTypeForItem(
        _ chatLayout: ChatCollectionViewLayout,
        at indexPath: IndexPath
    ) -> ChatItemPinningType?

    /// `ChatCollectionViewLayout` will call this method to ask what size the item should have.
    ///
    /// **NB:**
    ///
    /// If you are trying to speed up the layout process by returning exact item sizes in this method -
    /// do not forget to change `UICollectionReusableView.preferredLayoutAttributesFitting(...)` method and do not
    /// call `super.preferredLayoutAttributesFitting(...)` there as it will measure the `UIView`
    /// using Autolayout Engine anyway.
    ///
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - kind: Type of element represented by `ChatItemKind`.
    ///   - indexPath: Index path of the item.
    /// - Returns: `ChatItemSize`.
    func sizeForItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath
    ) -> ChatItemSize

    /// `ChatCollectionViewLayout` will call this method to ask what type of alignment the item should have.
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - kind: Type of element represented by `ChatItemKind`.
    ///   - indexPath: Index path of the item.
    /// - Returns: `ChatItemAlignment`.
    func alignmentForItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath
    ) -> ChatItemAlignment

    ///   Asks the delegate to modify a layout attributes instance so that it represents the initial visual state of an item
    ///   being inserted.
    ///
    ///   The `originalAttributes` instance is a reference type, and therefore can be modified directly.
    ///
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - kind: Type of element represented by `ChatItemKind`.
    ///   - indexPath: Index path of the item.
    ///   - originalAttributes: `ChatLayoutAttributes` that the `ChatCollectionViewLayout` is going to use.
    ///   - state: `InitialAttributesRequestType` instance. Represents when is this method being called.
    func initialLayoutAttributesForInsertedItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath,
        modifying originalAttributes: ChatLayoutAttributes,
        on state: InitialAttributesRequestType
    )

    ///   Asks the delegate to modify a layout attributes instance so that it represents the final visual state of an item
    ///   being removed via `UICollectionView.deleteSections(_:)`.
    ///
    ///   The `originalAttributes` instance is a reference type, and therefore can be modified directly.
    ///
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - kind: Type of element represented by `ChatItemKind`.
    ///   - indexPath: Index path of the item.
    ///   - originalAttributes: `ChatLayoutAttributes` that the `CollectionViewChatLayout` is going to use.
    func finalLayoutAttributesForDeletedItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath,
        modifying originalAttributes: ChatLayoutAttributes
    )

    ///   Returns the interval between items. If returns `nil` - the value from `ChatLayoutSettings` will be used.
    ///
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - kind: Type of element represented by `ChatItemKind`.
    ///   - indexPath: Index path of the item.
    func interItemSpacing(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        after indexPath: IndexPath
    ) -> CGFloat?

    ///   Returns the interval between sections. If returns `nil` - the value from `ChatLayoutSettings` will be used.
    ///
    /// - Parameters:
    ///   - chatLayout: `ChatCollectionViewLayout` reference.
    ///   - kind: Type of element represented by `ChatItemKind`.
    ///   - sectionIndex: Index of the section.
    func interSectionSpacing(
        _ chatLayout: ChatCollectionViewLayout,
        after sectionIndex: Int
    ) -> CGFloat?
}

/// Default extension.
extension ChatLayoutDelegate {
    /// Default implementation returns: `false`.
    func shouldPresentHeader(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool {
        false
    }

    /// Default implementation returns: `false`.
    func shouldPresentFooter(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool {
        false
    }

    /// Default implementation returns: `false`.
    func shouldPinHeaderToVisibleBounds(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool {
        false
    }

    /// Default implementation returns: `nil`.
    func pinningTypeForItem(
        _ chatLayout: ChatCollectionViewLayout,
        at indexPath: IndexPath
    ) -> ChatItemPinningType? {
        nil
    }

    /// Default implementation returns: `false`.
    func shouldPinFooterToVisibleBounds(
        _ chatLayout: ChatCollectionViewLayout,
        at sectionIndex: Int
    ) -> Bool {
        false
    }

    /// Default implementation returns: `ItemSize.auto`.
    func sizeForItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath
    ) -> ChatItemSize {
        .auto
    }

    /// Default implementation returns: `ChatItemAlignment.fullWidth`.
    func alignmentForItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath
    ) -> ChatItemAlignment {
        .fullWidth
    }

    /// Default implementation sets a `ChatLayoutAttributes.alpha` to zero.
    func initialLayoutAttributesForInsertedItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath,
        modifying originalAttributes: ChatLayoutAttributes,
        on state: InitialAttributesRequestType
    ) {
        originalAttributes.alpha = 0
    }

    /// Default implementation sets a `ChatLayoutAttributes.alpha` to zero.
    func finalLayoutAttributesForDeletedItem(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        at indexPath: IndexPath,
        modifying originalAttributes: ChatLayoutAttributes
    ) {
        originalAttributes.alpha = 0
    }

    /// Default implementation returns: `nil`.
    func interItemSpacing(
        _ chatLayout: ChatCollectionViewLayout,
        of kind: ChatItemKind,
        after indexPath: IndexPath
    ) -> CGFloat? {
        nil
    }

    /// Default implementation returns: `nil`.
    func interSectionSpacing(
        _ chatLayout: ChatCollectionViewLayout,
        after sectionIndex: Int
    ) -> CGFloat? {
        nil
    }
}
