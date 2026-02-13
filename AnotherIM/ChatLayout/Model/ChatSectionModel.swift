import UIKit

@MainActor
struct ChatSectionModel<Layout: ChatLayoutRepresentation> {
    let id: UUID

    let interSectionSpacing: CGFloat

    private(set) var items: ContiguousArray<ChatItemModel>

    var hasPinnedItems: Bool {
        !pinnedIndexes.isEmpty
    }

    private(set) var pinnedIndexes = [ChatItemPinningType: ContiguousArray<Int>]()

    var offsetY: CGFloat = 0

    private unowned var collectionLayout: Layout

    var frame: CGRect {
        let additionalInsets = collectionLayout.settings.additionalInsets
        return CGRect(
            x: 0,
            y: offsetY,
            width: collectionLayout.visibleBounds.width - additionalInsets.left - additionalInsets.right,
            height: height
        )
    }

    var height: CGFloat {
        guard let lastItem = items.last else { return .zero }
        return lastItem.frame.maxY
    }

    var locationHeight: CGFloat {
        offsetY + height
    }

    // MARK: - Constructor

    init(
        id: UUID = UUID(),
        interSectionSpacing: CGFloat,
        items: ContiguousArray<ChatItemModel> = [],
        collectionLayout: Layout
    ) {
        self.id = id
        self.interSectionSpacing = interSectionSpacing
        self.items = items
        self.collectionLayout = collectionLayout
    }

    // MARK: - Assemble Layout

    mutating func assembleLayout() {
        var offsetY: CGFloat = 0
        pinnedIndexes = [:]

        let shouldCollectPinned = collectionLayout.settings.pinnableItems == .cells

        items.withUnsafeMutableBufferPointer { buffer in
            for index in 0..<buffer.count {
                buffer[index].offsetY = offsetY
                let spacing = (index < buffer.count - 1) ? buffer[index].interItemSpacing : 0
                offsetY += buffer[index].size.height + spacing

                if shouldCollectPinned, let pinningType = buffer[index].pinningType {
                    pinnedIndexes[pinningType, default: ContiguousArray()].append(index)
                }
            }
        }
    }

    // MARK: - Updaters

    mutating func set(items: ContiguousArray<ChatItemModel>) {
        self.items = items
    }

    private mutating func offsetEverything(below index: Int, by heightDiff: CGFloat) {
        guard heightDiff != 0 else { return }
        let nextIndex = index + 1
        guard nextIndex < items.count else { return }

        for idx in nextIndex..<items.count {
            items[idx].offsetY += heightDiff
        }
    }

    // MARK: To use when its is important to make the correct insertion

    mutating func setAndAssemble(item: ChatItemModel, at index: Int) {
        guard index < items.count else {
            assertionFailure("Incorrect item index.")
            return
        }

        let oldItem = items[index]
        items[index] = item

        let oldPinningType = oldItem.pinningType
        let newPinningType = item.pinningType

        if let oldPinningType, oldPinningType != newPinningType {
            if var oldPinnedIndexes = pinnedIndexes[oldPinningType] {
                if let position = oldPinnedIndexes.firstIndex(of: index) {
                    oldPinnedIndexes.remove(at: position)
                }
                pinnedIndexes[oldPinningType] = oldPinnedIndexes.isEmpty ? nil : oldPinnedIndexes
            }
        }

        if let newPinningType {
            var newPinnedIndexes = pinnedIndexes[newPinningType] ?? ContiguousArray<Int>()
            if newPinnedIndexes.contains(index) == false {
                newPinnedIndexes.append(index)
            }
            newPinnedIndexes.sort()
            pinnedIndexes[newPinningType] = newPinnedIndexes
        }

        let heightDifference = item.size.height - oldItem.size.height
        offsetEverything(below: index, by: heightDifference)
    }

    // MARK: - To use only within process(updateItems:)

    mutating func insert(_ item: ChatItemModel, at index: Int) {
        guard index <= items.count else {
            assertionFailure("Incorrect item index.")
            return
        }
        items.insert(item, at: index)
    }

    mutating func replace(_ item: ChatItemModel, at index: Int) {
        guard index <= items.count else {
            assertionFailure("Incorrect item index.")
            return
        }
        items[index] = item
    }

    mutating func remove(at index: Int) {
        guard index < items.count else {
            assertionFailure("Incorrect item index.")
            return
        }
        items.remove(at: index)
    }
}
