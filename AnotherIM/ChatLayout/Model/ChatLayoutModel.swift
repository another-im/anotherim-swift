import UIKit

@MainActor
final class ChatLayoutModel<Layout: ChatLayoutRepresentation> {
    private(set) var sections: ContiguousArray<ChatSectionModel<Layout>>

    private unowned var collectionLayout: Layout

    private var sectionIndexByIdentifierCache: [UUID: Int]?

    private var itemPathByIdentifierCache: [UUID: ChatItemPath]?

    private(set) var hasPinnedItems: Bool = false

    // MARK: - Constructor

    init(sections: ContiguousArray<ChatSectionModel<Layout>>, collectionLayout: Layout) {
        self.sections = sections
        self.collectionLayout = collectionLayout
    }

    // MARK: - Assemble Layout

    func assembleLayout() {
        var hasPinnedItems = false
        var offsetY: CGFloat = collectionLayout.settings.additionalInsets.top

        var sectionIndexByIdentifierCache = [UUID: Int](minimumCapacity: sections.count)
        let capacity = sections.reduce(into: 0) { $0 += $1.items.count }
        var itemPathByIdentifierCache = [UUID: ChatItemPath](minimumCapacity: capacity)

        sections.withUnsafeMutableBufferPointer { directlyMutableSections in
            for sectionIndex in 0..<directlyMutableSections.count {
                sectionIndexByIdentifierCache[directlyMutableSections[sectionIndex].id] = sectionIndex
                directlyMutableSections[sectionIndex].offsetY = offsetY
                offsetY += directlyMutableSections[sectionIndex].height + (sectionIndex < directlyMutableSections.count - 1 ? directlyMutableSections[sectionIndex].interSectionSpacing : 0)
                for itemIndex in 0..<directlyMutableSections[sectionIndex].items.count {
                    let key = directlyMutableSections[sectionIndex].items[itemIndex].id
                    itemPathByIdentifierCache[key] = ChatItemPath(item: itemIndex, section: sectionIndex)
                }
                if !hasPinnedItems, directlyMutableSections[sectionIndex].hasPinnedItems {
                    hasPinnedItems = true
                }
            }
        }

        self.itemPathByIdentifierCache = itemPathByIdentifierCache
        self.sectionIndexByIdentifierCache = sectionIndexByIdentifierCache
        self.hasPinnedItems = hasPinnedItems
    }

    // MARK: - To use when its is important to make the correct insertion

    func setAndAssemble(item: ChatItemModel, sectionIndex: Int, itemIndex: Int) {
        guard sectionIndex < sections.count else {
            assertionFailure("Incorrect section index.")
            return
        }

        let oldSection = sections[sectionIndex]
        sections[sectionIndex].setAndAssemble(item: item, at: itemIndex)
        let heightDiff = sections[sectionIndex].height - oldSection.height
        offsetEverything(below: sectionIndex, by: heightDiff)

        if !hasPinnedItems, sections[sectionIndex].hasPinnedItems {
            hasPinnedItems = true
        }
    }

    func itemPath(by itemId: UUID) -> ChatItemPath? {
        guard let itemPathByIdentifierCache else {
            for (sectionIndex, section) in sections.enumerated() {
                if let itemIndex = section.items.firstIndex(where: { $0.id == itemId }) {
                    return ChatItemPath(item: itemIndex, section: sectionIndex)
                }
            }

            return nil
        }
        return itemPathByIdentifierCache[itemId]
    }

    private func offsetEverything(below index: Int, by heightDiff: CGFloat) {
        guard heightDiff != 0 else { return }
        
        if index < sections.count &- 1 {
            let nextIndex = index &+ 1
            sections.withUnsafeMutableBufferPointer { directlyMutableSections in
                nonisolated(unsafe) let directlyMutableSections = directlyMutableSections
                DispatchQueue.concurrentPerform(iterations: directlyMutableSections.count &- nextIndex) { internalIndex in
                    directlyMutableSections[internalIndex &+ nextIndex].offsetY += heightDiff
                }
            }
        }
    }

    func findPinnedItemBefore(_ indexPath: IndexPath, pinningType: ChatItemPinningType) -> IndexPath? {
        for sectionIndex in (0...indexPath.section).reversed() {
            let section = sections[sectionIndex]
            guard let pinnedIndexes = section.pinnedIndexes[pinningType] else {
                continue
            }
            for stickyItemIndex in (0..<pinnedIndexes.count).reversed() {
                let index = pinnedIndexes[stickyItemIndex]

                if sectionIndex == indexPath.section, index < indexPath.item {
                    return IndexPath(item: index, section: sectionIndex)
                }

                if sectionIndex < indexPath.section {
                    return IndexPath(item: index, section: sectionIndex)
                }
            }
        }
        return nil
    }

    func findPinnedItemAfter(_ indexPath: IndexPath, pinningType: ChatItemPinningType) -> IndexPath? {
        for sectionIndex in indexPath.section..<sections.count {
            let section = sections[sectionIndex]
            guard let pinnedIndexes = section.pinnedIndexes[pinningType] else {
                continue
            }
            for stickyItemIndex in 0..<pinnedIndexes.count {
                let index = pinnedIndexes[stickyItemIndex]

                if sectionIndex == indexPath.section, index > indexPath.item {
                    return IndexPath(item: index, section: sectionIndex)
                }

                if sectionIndex > indexPath.section {
                    return IndexPath(item: index, section: sectionIndex)
                }
            }
        }
        return nil
    }

    // MARK: - To use only within process(updateItems:)

    func insertSection(_ section: ChatSectionModel<Layout>, at sectionIndex: Int) {
        var sections = sections
        guard sectionIndex <= sections.count else {
            assertionFailure("Incorrect section index.")
            return
        }

        sections.insert(section, at: sectionIndex)
        self.sections = sections
        resetCache()
    }

    func removeSection(by sectionIdentifier: UUID) {
        guard let sectionIndex = sections.firstIndex(where: { $0.id == sectionIdentifier }) else {
            assertionFailure("Incorrect section identifier.")
            return
        }
        sections.remove(at: sectionIndex)
        resetCache()
    }

    func removeSection(for sectionIndex: Int) {
        sections.remove(at: sectionIndex)
        resetCache()
    }

    func insertItem(_ item: ChatItemModel, at indexPath: IndexPath) {
        sections[indexPath.section].insert(item, at: indexPath.item)
        resetCache()
    }

    func replaceItem(_ item: ChatItemModel, at indexPath: IndexPath) {
        sections[indexPath.section].replace(item, at: indexPath.item)
        resetCache()
    }

    func removeItem(by itemId: UUID) {
        var itemPath: ChatItemPath?
        for (sectionIndex, section) in sections.enumerated() {
            if let itemIndex = section.items.firstIndex(where: { $0.id == itemId }) {
                itemPath = ChatItemPath(item: itemIndex, section: sectionIndex)
                break
            }
        }
        guard let path = itemPath else {
            assertionFailure("Incorrect item identifier.")
            return
        }
        sections[path.section].remove(at: path.item)
        resetCache()
    }

    private func resetCache() {
        itemPathByIdentifierCache = nil
        sectionIndexByIdentifierCache = nil
    }
}
