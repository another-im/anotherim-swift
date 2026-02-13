import UIKit

// swiftlint:disable type_body_length
// swiftlint:disable file_length
@MainActor
final class ChatStateController<Layout: ChatLayoutRepresentation> {
    // Helps to reduce the amount of looses in bridging calls to objc `UICollectionView` getter methods.
    @MainActor
    struct AdditionalLayoutAttributes {
        fileprivate let additionalInsets: UIEdgeInsets

        fileprivate let viewSize: CGSize

        fileprivate let adjustedContentInsets: UIEdgeInsets

        fileprivate let visibleBounds: CGRect

        fileprivate let layoutFrame: CGRect

        fileprivate init(_ layoutRepresentation: ChatLayoutRepresentation) {
            viewSize = layoutRepresentation.viewSize
            adjustedContentInsets = layoutRepresentation.adjustedContentInset
            visibleBounds = layoutRepresentation.visibleBounds
            layoutFrame = layoutRepresentation.layoutFrame
            additionalInsets = layoutRepresentation.settings.additionalInsets
        }
    }

    private struct ItemToRestore {
        var globalIndex: Int
        var offset: CGFloat
    }

    private enum GlobalIndexModel {
        case beforeUpdate
        case model(ChatLayoutModel<Layout>)

        var layout: ChatLayoutModel<Layout>? {
            guard case let .model(layout) = self else { return nil }
            return layout
        }
    }

    private enum CompensatingAction {
        case insert(spacing: CGFloat)
        case delete(spacing: CGFloat)
        case frameUpdate(previousFrame: CGRect, newFrame: CGRect, previousSpacing: CGFloat, newSpacing: CGFloat)
    }

    private enum TraverseState {
        case notFound
        case found
        case done
    }

    // This thing exists here as `UICollectionView` calls `targetContentOffset(forProposedContentOffset proposedContentOffset: CGPoint)`
    // only once at the beginning of the animated updates. But we must compensate the other changes that happened during the update.
    var batchUpdateCompensatingOffset: CGFloat = 0

    var proposedCompensatingOffset: CGFloat = 0

    var totalProposedCompensatingOffset: CGFloat = 0

    var isAnimatedBoundsChange = false

    private(set) var reloadedIndexes: Set<IndexPath> = []

    private(set) var reconfiguredIndexes: Set<IndexPath> = []

    private(set) var insertedIndexes: Set<IndexPath> = []

    private(set) var deletedIndexes: Set<IndexPath> = []

    private(set) var reloadedSectionsIndexes: Set<Int> = []

    private(set) var insertedSectionsIndexes: Set<Int> = []

    private(set) var deletedSectionsIndexes: Set<Int> = []

    private var cachedAttributesState: (rect: CGRect, attributes: [ChatLayoutAttributes])?

    private var cachedAttributeObjects = [ChatModelState: [ChatItemPath: ChatLayoutAttributes]]()

    private var layoutBeforeUpdate: ChatLayoutModel<Layout>

    private var layoutAfterUpdate: ChatLayoutModel<Layout>?

    private unowned var layoutRepresentation: Layout

    private(set) var pinnedIndexPaths = [ChatItemPinningType: PinnedIndexes]()

    struct PinnedIndexes {
        var current: IndexPath
        var next: IndexPath?
    }

    // MARK: - Constructor

    init(layoutRepresentation: Layout) {
        self.layoutRepresentation = layoutRepresentation
        layoutBeforeUpdate = ChatLayoutModel(sections: [], collectionLayout: self.layoutRepresentation)
        resetCachedAttributeObjects()
    }

    // MARK: - Cache

    func resetCachedAttributes() {
        cachedAttributesState = nil
    }

    func resetCachedAttributeObjects() {
        for state in ChatModelState.allCases {
            resetCachedAttributeObjects(at: state)
        }
    }

    private func resetCachedAttributeObjects(at state: ChatModelState) {
        cachedAttributeObjects[state] = [:]
    }

    // MARK: - Layout Helpers

    func set(
        _ sections: ContiguousArray<ChatSectionModel<Layout>>,
        at state: ChatModelState
    ) {
        let layoutModel = ChatLayoutModel(sections: sections, collectionLayout: layoutRepresentation)
        layoutModel.assembleLayout()

        switch state {
        case .beforeUpdate:
            layoutBeforeUpdate = layoutModel

        case .afterUpdate:
            layoutAfterUpdate = layoutModel
        }
    }

    func contentHeight(at state: ChatModelState) -> CGFloat {
        let locationHeight: CGFloat?

        switch state {
        case .beforeUpdate:
            locationHeight = layoutBeforeUpdate.sections.withUnsafeBufferPointer { $0.last?.locationHeight }

        case .afterUpdate:
            locationHeight = layoutAfterUpdate?.sections.withUnsafeBufferPointer { $0.last?.locationHeight }
        }

        guard let locationHeight else { return 0 }
        return locationHeight + layoutRepresentation.settings.additionalInsets.bottom
    }

    func layoutAttributesForElements(
        in rect: CGRect,
        state: ChatModelState,
        ignoreCache: Bool = false
    ) -> [ChatLayoutAttributes] {
        let predicate: (ChatLayoutAttributes) -> ComparisonResult = { attributes in
            if attributes.frame.intersects(rect) {
                return .orderedSame
            } else if attributes.frame.minY >= rect.maxY {
                return .orderedDescending
            } else if attributes.frame.maxY <= rect.minY {
                return .orderedAscending
            }
            return .orderedSame
        }

        let shouldApplyPinning = (layoutRepresentation.settings.pinnableItems == .cells) && !ignoreCache

        if
            !ignoreCache,
            !shouldApplyPinning,
            let cached = cachedAttributesState,
            cached.rect.contains(rect)
        {
            return cached.attributes.withUnsafeBufferPointer { $0.binarySearchRange(predicate) }
        }

        let totalRect: CGRect
        switch state {
        case .beforeUpdate:
            totalRect = rect.inset(
                by: UIEdgeInsets(
                    top: -rect.height / 2,
                    left: -rect.width / 2,
                    bottom: -rect.height / 2,
                    right: -rect.width / 2
                )
            )

        case .afterUpdate:
            totalRect = rect
        }

        let attributes = allAttributes(
            at: state,
            visibleRect: totalRect,
            withPinning: shouldApplyPinning
        )

        if !ignoreCache, !shouldApplyPinning {
            cachedAttributesState = (rect: totalRect, attributes: attributes)
        }

        if rect == totalRect {
            return attributes
        }

        return attributes.withUnsafeBufferPointer { $0.binarySearchRange(predicate) }
    }

    func layout(at state: ChatModelState) -> ChatLayoutModel<Layout> {
        switch state {
        case .beforeUpdate:
            return layoutBeforeUpdate

        case .afterUpdate:
            guard let layoutAfterUpdate else {
                assertionFailure("Internal inconsistency. Layout at \(state) is missing.")
                return ChatLayoutModel(sections: [], collectionLayout: layoutRepresentation)
            }
            return layoutAfterUpdate
        }
    }

    // MARK: - Item Helpers

    func item(for itemPath: ChatItemPath, at state: ChatModelState) -> ChatItemModel? {
        let layout = layout(at: state)

        guard itemPath.section < layout.sections.count, itemPath.item < layout.sections[itemPath.section].items.count else {
            // This occurs when getting layout attributes for initial / final animations
            return nil
        }
        return layout.sections[itemPath.section].items[itemPath.item]
    }

    func itemAttributes(
        for itemPath: ChatItemPath,
        predefinedFrame: CGRect? = nil,
        at state: ChatModelState,
        withPinning: Bool = false,
        additionalAttributes: AdditionalLayoutAttributes? = nil
    ) -> ChatLayoutAttributes? {
        let additionalAttributes = additionalAttributes ?? AdditionalLayoutAttributes(layoutRepresentation)

        let attributes: ChatLayoutAttributes
        let itemIndexPath = itemPath.indexPath
        let layout = layout(at: state)

        let isPinnedNow = withPinning && (itemIndexPath == pinnedIndexPaths[.top]?.current || itemIndexPath == pinnedIndexPaths[.bottom]?.current)

        guard itemPath.section < layout.sections.count, itemPath.item < layout.sections[itemPath.section].items.count else {
            // This occurs when getting layout attributes for initial / final animations
            return nil
        }
        guard
            let itemFrame = predefinedFrame ?? itemFrame(
                for: itemPath,
                at: state,
                isFinal: true,
                withPinning: withPinning,
                additionalAttributes: additionalAttributes
            ),
            let item = item(for: itemPath, at: state) else {
            return nil
        }
        let baseZ: Int = (item.pinningType != nil) ? 100 : 0
        if let cachedAttributes = cachedAttributeObjects[state]?[itemPath] {
            attributes = cachedAttributes
        } else {
            attributes = ChatLayoutAttributes(forCellWith: itemIndexPath)
            cachedAttributeObjects[state]?[itemPath] = attributes
        }
        attributes.frame = itemFrame
        attributes.indexPath = itemIndexPath
        attributes.zIndex = isPinnedNow ? 10_000 : baseZ
        attributes.alignment = item.alignment
        attributes.interItemSpacing = item.interItemSpacing
        attributes.pinningType = item.pinningType

        attributes.viewSize = additionalAttributes.viewSize
        attributes.adjustedContentInsets = additionalAttributes.adjustedContentInsets
        attributes.visibleBoundsSize = additionalAttributes.visibleBounds.size
        attributes.layoutFrame = additionalAttributes.layoutFrame
        attributes.additionalInsets = additionalAttributes.additionalInsets

        return attributes
    }

    func itemFrame(
        for itemPath: ChatItemPath,
        at state: ChatModelState,
        isFinal: Bool = false,
        withPinning: Bool = false,
        additionalAttributes: AdditionalLayoutAttributes? = nil
    ) -> CGRect? {
        let additionalAttributes = additionalAttributes ?? AdditionalLayoutAttributes(layoutRepresentation)
        let layout = layout(at: state)

        guard itemPath.section < layout.sections.count else { return nil }
        guard let item = item(for: itemPath, at: state) else {
            // This occurs when getting layout attributes for initial / final animations
            return nil
        }

        let section = layout.sections[itemPath.section]
        var frame = item.frame
        let diffX: CGFloat
        let visibleBounds = additionalAttributes.visibleBounds
        let additionalInsets = additionalAttributes.additionalInsets

        switch item.alignment {
        case .leading:
            diffX = additionalInsets.left

        case .trailing:
            diffX = visibleBounds.size.width - frame.width - additionalInsets.right

        case .center:
            let availableWidth = visibleBounds.size.width - additionalInsets.right - additionalInsets.left
            diffX = additionalInsets.left + availableWidth / 2 - frame.width / 2

        case .fullWidth:
            diffX = additionalInsets.left
            frame.size.width = additionalAttributes.layoutFrame.size.width
        }

        frame.offsettingBy(diffX: diffX, diffY: section.offsetY)

        if isFinal {
            offsetByCompensation(frame: &frame, at: itemPath, for: state, backward: true)
        }

        if
            layoutRepresentation.keepContentAtBottomOfVisibleArea == true,
            !(withPinning && isPinnedItem(indexPath: itemPath.indexPath)),
            !isLayoutBiggerThanVisibleBounds(at: state, withFullCompensation: false, visibleBounds: visibleBounds) {
            frame.offsettingBy(
                diffX: 0,
                diffY: visibleBounds.height.rounded() - contentSize(for: state).height.rounded()
            )
        }

        if
            withPinning,
            layoutRepresentation.settings.pinnableItems == .cells,
            let pin = item.pinningType {
            let visible = additionalAttributes.visibleBounds
            let topLimit = visible.minY + additionalAttributes.additionalInsets.top
            let bottomLimit = visible.maxY - additionalAttributes.additionalInsets.bottom

            switch pin {
            case .top:
                frame.origin.y = max(frame.origin.y, topLimit)

                if
                    let next = pinnedIndexPaths[.top]?.next,
                    next != itemPath.indexPath,
                    let nextFrame = itemFrame(
                        for: next.itemPath,
                        at: state,
                        isFinal: isFinal,
                        withPinning: false,
                        additionalAttributes: additionalAttributes
                    ) {
                    frame.origin.y = min(frame.origin.y, nextFrame.minY - frame.height)
                }

            case .bottom:
                frame.origin.y = min(frame.origin.y, bottomLimit - frame.height)

                if
                    let next = pinnedIndexPaths[.bottom]?.next,
                    next != itemPath.indexPath,
                    let nextFrame = itemFrame(
                        for: next.itemPath,
                        at: state,
                        isFinal: isFinal,
                        withPinning: false,
                        additionalAttributes: additionalAttributes
                    ) {
                    frame.origin.y = max(frame.origin.y, nextFrame.maxY)
                }
            }
        }

        return frame
    }

    func itemPath(by itemId: UUID, at state: ChatModelState) -> ChatItemPath? {
        layout(at: state).itemPath(by: itemId)
    }

    func section(at index: Int, at state: ChatModelState) -> ChatSectionModel<Layout> {
        return layout(at: state).sections[index]
    }

    func itemIdentifier(for itemPath: ChatItemPath, at state: ChatModelState) -> UUID? {
        let layout = layout(at: state)
        guard itemPath.section < layout.sections.count else {
            // This occurs when getting layout attributes for initial / final animations
            return nil
        }

        let sectionModel = layout.sections[itemPath.section]

        guard itemPath.item < layout.sections[itemPath.section].items.count else {
            // This occurs when getting layout attributes for initial / final animations
            return nil
        }
        let rowModel = sectionModel.items[itemPath.item]
        return rowModel.id
    }

    // MARK: - Processing

    func update(
        preferredSize: CGSize,
        alignment: ChatItemAlignment,
        interItemSpacing: CGFloat,
        pinningType: ChatItemPinningType?,
        for itemPath: ChatItemPath,
        at state: ChatModelState
    ) {
        guard var item = item(for: itemPath, at: state) else {
            assertionFailure("Item at index path (\(itemPath.section) - \(itemPath.item)) does not exist.")
            return
        }

        let previousFrame = item.frame
        let previousInterItemSpacing = item.interItemSpacing
        cachedAttributesState = nil
        item.alignment = alignment
        item.pinningType = pinningType
        item.calculatedSize = preferredSize
        item.calculatedOnce = true

        switch state {
        case .beforeUpdate:
            layoutBeforeUpdate.setAndAssemble(
                item: item,
                sectionIndex: itemPath.section,
                itemIndex: itemPath.item
            )

        case .afterUpdate:
            layoutAfterUpdate?.setAndAssemble(
                item: item,
                sectionIndex: itemPath.section,
                itemIndex: itemPath.item
            )
        }

        let isLastItemInSection = isLastItemInSection(itemPath, at: state)
        let frameUpdateAction = CompensatingAction.frameUpdate(
            previousFrame: previousFrame,
            newFrame: item.frame,
            previousSpacing: isLastItemInSection ? 0 : previousInterItemSpacing,
            newSpacing: isLastItemInSection ? 0 : interItemSpacing
        )

        compensateOffsetIfNeeded(for: itemPath, action: frameUpdateAction)
    }

    func process(changeItems: [ChatChangeItem]) {
        var itemToRestore: ItemToRestore?

        if
            layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates,
            let lastVisibleAttribute = allAttributes(at: .beforeUpdate, visibleRect: layoutRepresentation.visibleBounds, withPinning: false).last,
            let itemFrame = itemFrame(for: lastVisibleAttribute.indexPath.itemPath, at: .beforeUpdate) {
            itemToRestore = ItemToRestore(
                globalIndex: globalIndexFor(lastVisibleAttribute.indexPath.itemPath, state: .beforeUpdate),
                offset: (itemFrame.maxY - layoutRepresentation.visibleBounds.maxY).rounded()
            )
        }
        batchUpdateCompensatingOffset = 0
        proposedCompensatingOffset = 0

        var afterUpdateModel = layoutAfterUpdate ?? ChatLayoutModel(sections: layoutBeforeUpdate.sections, collectionLayout: layoutRepresentation)

        resetCachedAttributeObjects()

        var reloadedSectionsIndexesArray = [Int]()
        var deletedSectionsIndexesArray = [Int]()
        var insertedSectionsIndexesArray = [(Int, ChatSectionModel<Layout>?)]()

        var reloadedItemsIndexesArray = [IndexPath]()
        var reconfiguredItemsIndexesArray = [IndexPath]()
        var deletedItemsIndexesArray = [IndexPath]()
        var insertedItemsIndexesArray = [(IndexPath, ChatItemModel?)]()

        var visibleBoundsBeforeUpdate = layoutRepresentation.visibleBounds

        for item in changeItems {
            switch item {
            case let .sectionReload(sectionIndex):
                reloadedSectionsIndexes.insert(sectionIndex)
                reloadedSectionsIndexesArray.append(sectionIndex)

            case let .itemReload(itemIndexPath: indexPath):
                reloadedItemsIndexesArray.append(indexPath)

            case let .itemReconfigure(itemIndexPath: indexPath):
                reconfiguredItemsIndexesArray.append(indexPath)

            case let .sectionDelete(sectionIndex):
                deletedSectionsIndexes.insert(sectionIndex)
                deletedSectionsIndexesArray.append(sectionIndex)

            case let .itemDelete(itemIndexPath: indexPath):
                deletedIndexes.insert(indexPath)
                deletedItemsIndexesArray.append(indexPath)

            case let .sectionInsert(sectionIndex):
                insertedSectionsIndexes.insert(sectionIndex)
                insertedSectionsIndexesArray.append((sectionIndex, nil))

            case let .itemInsert(itemIndexPath: indexPath):
                insertedIndexes.insert(indexPath)
                insertedItemsIndexesArray.append((indexPath, nil))
            }
        }

        deletedSectionsIndexesArray = deletedSectionsIndexesArray.sorted(by: { $0 > $1 })
        insertedSectionsIndexesArray = insertedSectionsIndexesArray.sorted(by: { $0.0 < $1.0 })

        deletedItemsIndexesArray = deletedItemsIndexesArray.sorted(by: { $0 > $1 })
        insertedItemsIndexesArray = insertedItemsIndexesArray.sorted(by: { $0.0 < $1.0 })

        updateReloadedSections(indexesArray: reloadedSectionsIndexesArray, afterUpdateModel: &afterUpdateModel)
        updateDeletedSections(indexesArray: deletedSectionsIndexesArray, afterUpdateModel: &afterUpdateModel, itemToRestore: &itemToRestore)
        updateInsertedSections(indexesArray: insertedSectionsIndexesArray, afterUpdateModel: &afterUpdateModel, itemToRestore: &itemToRestore)

        updateDeletedItems(indexesArray: deletedItemsIndexesArray, afterUpdateModel: &afterUpdateModel, itemToRestore: &itemToRestore)
        updateInsertedItems(indexesArray: insertedItemsIndexesArray, afterUpdateModel: &afterUpdateModel, itemToRestore: &itemToRestore, visibleBounds: &visibleBoundsBeforeUpdate)
        updateReloadedItems(indexesArray: reloadedItemsIndexesArray, afterUpdateModel: &afterUpdateModel, visibleBounds: &visibleBoundsBeforeUpdate)
        updateReconfiguredItems(indexesArray: reconfiguredItemsIndexesArray, afterUpdateModel: &afterUpdateModel, visibleBounds: &visibleBoundsBeforeUpdate)

        var afterUpdateModelSections = afterUpdateModel.sections
        afterUpdateModelSections.withUnsafeMutableBufferPointer { directlyMutableSections in
            for index in 0..<directlyMutableSections.count {
                directlyMutableSections[index].assembleLayout()
            }
        }
        afterUpdateModel = ChatLayoutModel(sections: afterUpdateModelSections, collectionLayout: layoutRepresentation)
        afterUpdateModel.assembleLayout()

        layoutAfterUpdate = afterUpdateModel
        updatePinnedInfo(at: .afterUpdate)

        // Calculating potential content offset changes after the updates
        if
            layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates,
            let itemToRestore,
            let itemPath = itemPathFor(itemToRestore.globalIndex, state: .model(afterUpdateModel)),
            let itemFrame = itemFrame(for: itemPath, at: .afterUpdate),
            isLayoutBiggerThanVisibleBounds(at: .afterUpdate, visibleBounds: layoutRepresentation.visibleBounds) {
            let newProposedCompensationOffset = (itemFrame.maxY - itemToRestore.offset) - layoutRepresentation.visibleBounds.maxY
            proposedCompensatingOffset = newProposedCompensationOffset
        }
        totalProposedCompensatingOffset = proposedCompensatingOffset
    }

    func commitUpdates() {
        insertedIndexes = []
        insertedSectionsIndexes = []

        reloadedIndexes = []
        reconfiguredIndexes = []
        reloadedSectionsIndexes = []

        deletedIndexes = []
        deletedSectionsIndexes = []

        layoutBeforeUpdate = layout(at: .afterUpdate)
        layoutAfterUpdate = nil

        totalProposedCompensatingOffset = 0

        cachedAttributeObjects[.beforeUpdate] = cachedAttributeObjects[.afterUpdate]
        resetCachedAttributeObjects(at: .afterUpdate)
    }

    // MARK: - Processing Helpers

    private func applyConfiguration(_ configuration: ChatItemModel.Configuration, to item: inout ChatItemModel) {
        item.alignment = configuration.alignment
        item.interItemSpacing = configuration.interItemSpacing
        item.pinningType = configuration.pinningType

        if let calculatedSize = configuration.calculatedSize {
            item.calculatedSize = calculatedSize
            item.calculatedOnce = true
        } else {
            item.resetSize()
        }
    }

    private func globalIndexFor(_ itemPath: ChatItemPath, state: GlobalIndexModel) -> Int {
        func numberOfItemsBeforeSection(_ sectionIndex: Int, state: GlobalIndexModel) -> Int {
            let layout = state.layout ?? layout(at: .beforeUpdate)
            var total = 0
            for index in 0..<max(sectionIndex, 0) {
                let section = layout.sections[index]
                total += section.items.count
            }
            return total
        }

        return numberOfItemsBeforeSection(itemPath.section, state: state) + itemPath.item
    }

    private func itemPathFor(_ globalIndex: Int, state: GlobalIndexModel) -> ChatItemPath? {
        let layout = state.layout ?? layout(at: .beforeUpdate)
        var sectionIndex = 0
        var itemsCount = 0
        for index in 0..<layout.sections.count {
            sectionIndex = index
            let section = layout.sections[index]
            let countIncludingThisSection = itemsCount + section.items.count
            if countIncludingThisSection > globalIndex { break }
            itemsCount = countIncludingThisSection
        }
        guard sectionIndex < layout.sections.count, sectionIndex >= 0 else {
            assertionFailure("Internal inconsistency. Section index \(sectionIndex) is invalid. Amount of sections is \(layout.sections.count).")
            return nil
        }
        let itemIndex = globalIndex - itemsCount
        let section = layout.sections[sectionIndex]
        guard itemIndex >= 0, itemIndex < section.items.count else {
            assertionFailure("Internal inconsistency. Item index \(itemIndex) is invalid. Amount of items is \(section.items.count).")
            return nil
        }
        return ChatItemPath(item: itemIndex, section: sectionIndex)
    }

    private func updateReloadedSections(
        indexesArray: [Int],
        afterUpdateModel: inout ChatLayoutModel<Layout>
    ) {
        for sectionIndex in indexesArray {
            var section = layoutBeforeUpdate.sections[sectionIndex]

            let oldItems = section.items
            let items: [ChatItemModel] = (0..<layoutRepresentation.numberOfItems(in: sectionIndex)).map { index in
                var newItem: ChatItemModel
                let itemIndexPath = IndexPath(item: index, section: sectionIndex)
                if index < oldItems.count {
                    newItem = oldItems[index]
                    let configuration = layoutRepresentation.configuration(at: itemIndexPath)
                    applyConfiguration(configuration, to: &newItem)
                } else {
                    newItem = ChatItemModel(with: layoutRepresentation.configuration(at: itemIndexPath))
                }
                return newItem
            }
            section.set(items: ContiguousArray(items))
            afterUpdateModel.removeSection(for: sectionIndex)
            afterUpdateModel.insertSection(section, at: sectionIndex)
        }
    }

    private func updateDeletedSections(
        indexesArray: [Int],
        afterUpdateModel: inout ChatLayoutModel<Layout>,
        itemToRestore: inout ItemToRestore?
    ) {
        for sectionIndex in indexesArray {
            afterUpdateModel.removeSection(for: sectionIndex)
            if layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates {
                if let localItemToRestore = itemToRestore {
                    guard let originalIndexPath = itemPathFor(localItemToRestore.globalIndex, state: .beforeUpdate) else {
                        continue
                    }
                    if originalIndexPath.section >= sectionIndex {
                        if originalIndexPath.section != 0 {
                            if originalIndexPath.section == sectionIndex {
                                let previousSectionIndex = sectionIndex - 1
                                let previousSection = section(at: previousSectionIndex, at: .beforeUpdate)
                                if !previousSection.items.isEmpty {
                                    itemToRestore?.globalIndex = globalIndexFor(ChatItemPath(item: previousSection.items.count - 1, section: previousSectionIndex), state: .model(afterUpdateModel))
                                } else {
                                    itemToRestore = nil
                                }
                            } else {
                                let section = section(at: sectionIndex, at: .beforeUpdate)
                                itemToRestore?.globalIndex = localItemToRestore.globalIndex - section.items.count
                            }
                        } else {
                            itemToRestore = nil
                        }
                    }
                }
            }
        }
    }

    private func updateInsertedSections(
        indexesArray: [(Int, ChatSectionModel<Layout>?)],
        afterUpdateModel: inout ChatLayoutModel<Layout>,
        itemToRestore: inout ItemToRestore?
    ) {
        for (sectionIndex, section) in indexesArray {
            let insertedSection: ChatSectionModel<Layout>
            if let section {
                insertedSection = section
                afterUpdateModel.insertSection(section, at: sectionIndex)
            } else {
                let items = (0..<layoutRepresentation.numberOfItems(in: sectionIndex)).map { index -> ChatItemModel in
                    let itemIndexPath = IndexPath(item: index, section: sectionIndex)
                    return ChatItemModel(with: layoutRepresentation.configuration(at: itemIndexPath))
                }

                let section = ChatSectionModel(
                    interSectionSpacing: layoutRepresentation.interSectionSpacing(at: sectionIndex),
                    items: ContiguousArray(items),
                    collectionLayout: layoutRepresentation
                )

                insertedSection = section
                afterUpdateModel.insertSection(section, at: sectionIndex)
            }
            if layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates {
                if let localItemToRestore = itemToRestore {
                    guard let originalIndexPath = itemPathFor(localItemToRestore.globalIndex, state: .model(afterUpdateModel)) else {
                        continue
                    }
                    if localItemToRestore.globalIndex >= originalIndexPath.section {
                        itemToRestore?.globalIndex = localItemToRestore.globalIndex + insertedSection.items.count
                    }
                } else {
                    if !insertedSection.items.isEmpty {
                        itemToRestore?.globalIndex = globalIndexFor(ChatItemPath(item: insertedSection.items.count - 1, section: sectionIndex), state: .model(afterUpdateModel))
                    } else {
                        itemToRestore = nil
                    }
                }
            }
        }
    }

    private func updateDeletedItems(
        indexesArray: [IndexPath],
        afterUpdateModel: inout ChatLayoutModel<Layout>,
        itemToRestore: inout ItemToRestore?
    ) {
        for indexPath in indexesArray {
            guard let itemId = itemIdentifier(for: indexPath.itemPath, at: .beforeUpdate) else {
                assertionFailure("Item at index path (\(indexPath.section) - \(indexPath.item)) does not exist.")
                continue
            }

            afterUpdateModel.removeItem(by: itemId)

            if layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates {
                let globalIndex = globalIndexFor(indexPath.itemPath, state: .beforeUpdate)
                if
                    let localItemToRestore = itemToRestore,
                    localItemToRestore.globalIndex >= globalIndex {
                    if localItemToRestore.globalIndex != 0 {
                        itemToRestore?.globalIndex = localItemToRestore.globalIndex - 1
                    } else {
                        itemToRestore = nil
                    }
                }
            }
        }
    }

    private func updateInsertedItems(
        indexesArray: [(IndexPath, ChatItemModel?)],
        afterUpdateModel: inout ChatLayoutModel<Layout>,
        itemToRestore: inout ItemToRestore?,
        visibleBounds: inout CGRect
    ) {
        for (indexPath, item) in indexesArray {
            if let item {
                afterUpdateModel.insertItem(item, at: indexPath)
                visibleBounds.offsettingBy(diffX: 0, diffY: item.frame.height)
            } else {
                let item = ChatItemModel(with: layoutRepresentation.configuration(at: indexPath))
                visibleBounds.offsettingBy(diffX: 0, diffY: item.frame.height)
                afterUpdateModel.insertItem(item, at: indexPath)
            }

            if layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates {
                let globalIndex = globalIndexFor(indexPath.itemPath, state: .model(afterUpdateModel))
                if
                    let localItemToRestore = itemToRestore {
                    if globalIndex <= localItemToRestore.globalIndex + 1 {
                        itemToRestore?.globalIndex = localItemToRestore.globalIndex + 1
                    }
                } else {
                    itemToRestore = ItemToRestore(globalIndex: globalIndex, offset: 0)
                }
            }
        }
    }

    private func updateReloadedItems(
        indexesArray: [IndexPath],
        afterUpdateModel: inout ChatLayoutModel<Layout>,
        visibleBounds: inout CGRect
    ) {
        for indexPath in indexesArray {
            guard
                var item = item(for: indexPath.itemPath, at: .beforeUpdate),
                let indexPathAfterUpdate = afterUpdateModel.itemPath(by: item.id)?.indexPath
            else {
                assertionFailure("Item at index path (\(indexPath.section) - \(indexPath.item)) does not exist.")
                continue
            }
            reloadedIndexes.insert(indexPathAfterUpdate)

            let oldHeight = item.frame.height
            let configuration = layoutRepresentation.configuration(at: indexPathAfterUpdate)

            applyConfiguration(configuration, to: &item)

            afterUpdateModel.replaceItem(item, at: indexPathAfterUpdate)
            visibleBounds.offsettingBy(diffX: 0, diffY: item.frame.height - oldHeight)
        }
    }

    private func updateReconfiguredItems(
        indexesArray: [IndexPath],
        afterUpdateModel: inout ChatLayoutModel<Layout>,
        visibleBounds: inout CGRect
    ) {
        for indexPath in indexesArray {
            guard
                var item = item(for: indexPath.itemPath, at: .beforeUpdate),
                let indexPathAfterUpdate = afterUpdateModel.itemPath(by: item.id)?.indexPath
            else {
                assertionFailure("Item at index path (\(indexPath.section) - \(indexPath.item)) does not exist.")
                continue
            }
            reconfiguredIndexes.insert(indexPathAfterUpdate)

            let oldHeight = item.frame.height
            let configuration = layoutRepresentation.configuration(at: indexPathAfterUpdate)
            applyConfiguration(configuration, to: &item)
            afterUpdateModel.replaceItem(item, at: indexPathAfterUpdate)
            visibleBounds.offsettingBy(diffX: 0, diffY: item.frame.height - oldHeight)
        }
    }

    // MARK: - Pinning

    func updatePinnedInfo(at state: ChatModelState) {
        let layout = layout(at: state)

        guard layout.hasPinnedItems, layoutRepresentation.settings.pinnableItems == .cells else {
            pinnedIndexPaths = [:]
            return
        }

        let visible = layoutRepresentation.visibleBounds
        let visibleAttributes = layoutAttributesForElements(in: visible, state: state, ignoreCache: true)
            .sorted { $0.frame.minY < $1.frame.minY }

        guard !visibleAttributes.isEmpty else {
            pinnedIndexPaths = [:]
            return
        }

        let topLimit = (visible.minY + layoutRepresentation.settings.additionalInsets.top).rounded()
        let bottomLimit = (visible.maxY - layoutRepresentation.settings.additionalInsets.bottom).rounded()

        var result: [ChatItemPinningType: PinnedIndexes] = [:]

        let topReached = visibleAttributes
            .filter { $0.pinningType == .top }
            .last { $0.frame.minY.rounded() <= topLimit }?.indexPath
        if
            let topAnchor = visibleAttributes.first?.indexPath,
            let currentTop = topReached ?? layout.findPinnedItemBefore(topAnchor, pinningType: .top) {
            let nextTop = layout.findPinnedItemAfter(currentTop, pinningType: .top)
            result[.top] = PinnedIndexes(current: currentTop, next: nextTop)
        }

        let bottomReached = visibleAttributes
            .filter { $0.pinningType == .bottom }
            .first { $0.frame.maxY.rounded() >= bottomLimit }?.indexPath
        if
            let bottomAnchor = visibleAttributes.last?.indexPath,
            let currentBottom = bottomReached ?? layout.findPinnedItemAfter(bottomAnchor, pinningType: .bottom) {
            let nextBottom = layout.findPinnedItemBefore(currentBottom, pinningType: .bottom)
            result[.bottom] = PinnedIndexes(current: currentBottom, next: nextBottom)
        }

        pinnedIndexPaths = result
    }

    // MARK: - State Helpers

    func contentSize(for state: ChatModelState) -> CGSize {
        let contentHeight = contentHeight(at: state)
        guard contentHeight != 0 else { return .zero }
        // This is a workaround for `layoutAttributesForElementsInRect:` not getting invoked enough
        // times if `collectionViewContentSize.width` is not smaller than the width of the collection
        // view, minus horizontal insets. This results in visual defects when performing batch
        // updates. To work around this, we subtract 0.0001 from our content size width calculation;
        // this small decrease in `collectionViewContentSize.width` is enough to work around the
        // incorrect, internal collection view `CGRect` checks, without introducing any visual
        // differences for elements in the collection view.
        // See https://openradar.appspot.com/radar?id=5025850143539200 for more details.
        let contentSize = CGSize(width: layoutRepresentation.visibleBounds.size.width - 0.0001, height: contentHeight)
        return contentSize
    }

    func offsetByTotalCompensation(
        attributes: UICollectionViewLayoutAttributes?,
        for state: ChatModelState,
        backward: Bool = false
    ) {
        guard
            layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates,
            state == .afterUpdate,
            let attributes
        else {
            return
        }

        if backward, isLayoutBiggerThanVisibleBounds(at: .afterUpdate) {
            attributes.frame.offsettingBy(diffX: 0, diffY: totalProposedCompensatingOffset * -1)
        } else if !backward, isLayoutBiggerThanVisibleBounds(at: .afterUpdate) {
            attributes.frame.offsettingBy(diffX: 0, diffY: totalProposedCompensatingOffset)
        }
    }

    func isLayoutBiggerThanVisibleBounds(
        at state: ChatModelState,
        withFullCompensation: Bool = false,
        visibleBounds: CGRect? = nil
    ) -> Bool {
        let visibleBounds = visibleBounds ?? layoutRepresentation.visibleBounds
        let visibleBoundsHeight = visibleBounds.height + (withFullCompensation ? batchUpdateCompensatingOffset + proposedCompensatingOffset : 0)
        return contentHeight(at: state).rounded() > visibleBoundsHeight.rounded()
    }

    func isPinnedItem(indexPath: IndexPath) -> Bool {
        return indexPath == pinnedIndexPaths[.top]?.current || indexPath == pinnedIndexPaths[.bottom]?.current
    }

    // MARK: - Private Methods

    private func offsetByCompensation(
        frame: inout CGRect,
        at itemPath: ChatItemPath,
        for state: ChatModelState,
        backward: Bool = false
    ) {
        guard
            layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates,
            state == .afterUpdate,
            isLayoutBiggerThanVisibleBounds(at: .afterUpdate)
        else {
            return
        }
        frame.offsettingBy(diffX: 0, diffY: proposedCompensatingOffset * (backward ? -1 : 1))
    }

    private func compensateOffsetIfNeeded(
        for itemPath: ChatItemPath,
        action: CompensatingAction,
        visibleBounds: CGRect? = nil
    ) {
        guard layoutRepresentation.keepContentOffsetAtBottomOnBatchUpdates else { return }

        let visibleBounds = visibleBounds ?? layoutRepresentation.visibleBounds
        let minY = (visibleBounds.lowerPoint.y + batchUpdateCompensatingOffset + proposedCompensatingOffset).rounded()

        switch action {
        case let .insert(interItemSpacing):
            guard
                isLayoutBiggerThanVisibleBounds(at: .afterUpdate, visibleBounds: visibleBounds),
                let itemFrame = itemFrame(for: itemPath, at: .afterUpdate)
            else {
                return
            }
            if (itemFrame.minY - interItemSpacing).rounded() <= minY {
                proposedCompensatingOffset += itemFrame.height + interItemSpacing
            }

        case let .frameUpdate(previousFrame, newFrame, oldInterItemSpacing, newInterItemSpacing):
            guard
                isLayoutBiggerThanVisibleBounds(at: .afterUpdate, withFullCompensation: true, visibleBounds: visibleBounds),
                !isPinnedItem(indexPath: itemPath.indexPath)
            else {
                return
            }
            if newFrame.minY.rounded() <= minY {
                batchUpdateCompensatingOffset += newFrame.height - previousFrame.height + newInterItemSpacing - oldInterItemSpacing
            }

        case let .delete(interItemSpacing):
            guard
                isLayoutBiggerThanVisibleBounds(at: .beforeUpdate, visibleBounds: visibleBounds),
                let deletedFrame = itemFrame(for: itemPath, at: .beforeUpdate)
            else {
                return
            }
            if deletedFrame.minY.rounded() <= minY {
                // Changing content offset for deleted items using `invalidateLayout(with:) causes UI glitches.
                // So we are using targetContentOffset(forProposedContentOffset:) which is going to be called after.
                proposedCompensatingOffset -= (deletedFrame.height + interItemSpacing)
            }
        }
    }

    private func isLastItemInSection(_ itemPath: ChatItemPath, at state: ChatModelState) -> Bool {
        let layout = layout(at: state)
        
        if itemPath.section < layout.sections.count, itemPath.item < layout.sections[itemPath.section].items.count - 1 {
            return false
        } else {
            return true
        }
    }

    // MARK: - Attributes

    private func allAttributes(
        at state: ChatModelState,
        visibleRect: CGRect? = nil,
        withPinning: Bool = false
    ) -> [ChatLayoutAttributes] {
        let layout = layout(at: state)
        let additionalAttributes = AdditionalLayoutAttributes(layoutRepresentation)

        guard let visibleRect else {
            return allAttributesForDebug(
                layout: layout,
                state: state,
                additionalAttributes: additionalAttributes
            )
        }

        var traverseState: TraverseState = .notFound

        var allRects = ContiguousArray<(frame: CGRect, indexPath: ChatItemPath)>()
        allRects.reserveCapacity(200)

        for sectionIndex in 0..<layout.sections.count {
            let section = layout.sections[sectionIndex]

            guard traverseState != .done else { break }

            let startingIndex = firstCandidateItemIndex(
                in: sectionIndex,
                section: section,
                state: state,
                withPinning: withPinning,
                additionalAttributes: additionalAttributes,
                visibleRect: visibleRect,
                traverseState: traverseState
            )

            if startingIndex < section.items.count {
                for itemIndex in startingIndex..<section.items.count {
                    let itemPath = ChatItemPath(item: itemIndex, section: sectionIndex)

                    guard
                        let frame = itemFrame(
                            for: itemPath,
                            at: state,
                            isFinal: true,
                            withPinning: withPinning,
                            additionalAttributes: additionalAttributes
                        )
                    else {
                        continue
                    }

                    let isVisible = includeIfVisible(frame, in: visibleRect, traverseState: &traverseState)
                    if !isVisible, traverseState == .done { break }
                    if !isVisible { continue }

                    if state == .beforeUpdate || isAnimatedBoundsChange || !layoutRepresentation.processOnlyVisibleItemsOnAnimatedBatchUpdates {
                        allRects.append((frame: frame, indexPath: itemPath))
                    } else if shouldIncludeItemDuringAnimatedUpdates(itemPath, state: state, additionalAttributes: additionalAttributes) {
                        allRects.append((frame: frame, indexPath: itemPath))
                    }

                    if traverseState == .done { break }
                }
            }
        }

        if withPinning {
            func hasIndexPath(_ indexPath: IndexPath) -> Bool {
                allRects.contains(where: { $0.indexPath.indexPath == indexPath })
            }

            if let pinnedHeader = pinnedIndexPaths[.top]?.current, hasIndexPath(pinnedHeader) == false {
                if let pinnedFrame = itemFrame(
                    for: pinnedHeader.itemPath,
                    at: state,
                    isFinal: true,
                    withPinning: true,
                    additionalAttributes: additionalAttributes
                ) {
                    allRects.insert((frame: pinnedFrame, indexPath: pinnedHeader.itemPath), at: 0)
                }
            }

            if let pinnedFooter = pinnedIndexPaths[.bottom]?.current, hasIndexPath(pinnedFooter) == false {
                if let pinnedFrame = itemFrame(
                    for: pinnedFooter.itemPath,
                    at: state,
                    isFinal: true,
                    withPinning: true,
                    additionalAttributes: additionalAttributes
                ) {
                    allRects.append((frame: pinnedFrame, indexPath: pinnedFooter.itemPath))
                }
            }
        }

        return allRects.compactMap { frame, path -> ChatLayoutAttributes? in
            itemAttributes(
                for: path,
                predefinedFrame: frame,
                at: state,
                withPinning: withPinning,
                additionalAttributes: additionalAttributes
            )
        }
    }

    // MARK: - Attributes Helpers

    /// Debug purposes only
    private func allAttributesForDebug(
        layout: ChatLayoutModel<Layout>,
        state: ChatModelState,
        additionalAttributes: AdditionalLayoutAttributes
    ) -> [ChatLayoutAttributes] {
        var attributes = [ChatLayoutAttributes]()
        attributes.reserveCapacity(layout.sections.reduce(into: 0) { $0 += $1.items.count })
        for (sectionIndex, section) in layout.sections.enumerated() {
            for itemIndex in 0..<section.items.count {
                let itemPath = ChatItemPath(item: itemIndex, section: sectionIndex)
                if let itemAttributes = itemAttributes(for: itemPath, at: state, additionalAttributes: additionalAttributes) {
                    attributes.append(itemAttributes)
                }
            }
        }

        return attributes
    }

    private func firstCandidateItemIndex(
        in sectionIndex: Int,
        section: ChatSectionModel<Layout>,
        state: ChatModelState,
        withPinning: Bool,
        additionalAttributes: AdditionalLayoutAttributes,
        visibleRect: CGRect,
        traverseState: TraverseState
    ) -> Int {
        guard traverseState == .notFound, !section.items.isEmpty else { return 0 }

        func predicate(itemIndex: Int) -> ComparisonResult {
            let itemPath = ChatItemPath(item: itemIndex, section: sectionIndex)
            guard let itemFrame = itemFrame(
                for: itemPath,
                at: state,
                isFinal: true,
                withPinning: withPinning,
                additionalAttributes: additionalAttributes
            ) else {
                return .orderedDescending
            }
            if itemFrame.intersects(visibleRect) {
                return .orderedSame
            } else if itemFrame.minY >= visibleRect.maxY {
                return .orderedDescending
            } else if itemFrame.maxY <= visibleRect.minY {
                return .orderedAscending
            }
            return .orderedSame
        }

        guard
            [.orderedSame, .orderedDescending].contains(predicate(itemIndex: section.items.count - 1)),
            let firstMatchingIndex = ContiguousArray(0...section.items.count - 1).withUnsafeBufferPointer({ $0.binarySearch(predicate) })
        else {
            return section.items.count
        }

        var startingIndex = firstMatchingIndex
        for itemIndex in (0 ..< firstMatchingIndex).reversed() {
            let itemPath = ChatItemPath(item: itemIndex, section: sectionIndex)
            guard let itemFrame = itemFrame(for: itemPath, at: state, isFinal: true, additionalAttributes: additionalAttributes) else { continue }
            guard itemFrame.maxY >= visibleRect.minY else { break }
            startingIndex = itemIndex
        }
        return startingIndex
    }

    private func includeIfVisible(
        _ rect: CGRect,
        in visibleRect: CGRect,
        traverseState: inout TraverseState
    ) -> Bool {
        switch traverseState {
        case .notFound:
            if visibleRect.intersects(rect) {
                traverseState = .found
                return true
            } else {
                return false
            }

        case .found:
            if visibleRect.intersects(rect) {
                return true
            } else {
                if rect.minY >= visibleRect.maxY + batchUpdateCompensatingOffset + proposedCompensatingOffset {
                    traverseState = .done
                }
                return false
            }

        case .done:
            return false
        }
    }

    private func shouldIncludeItemDuringAnimatedUpdates(
        _ itemPath: ChatItemPath,
        state: ChatModelState,
        additionalAttributes: AdditionalLayoutAttributes
    ) -> Bool {
        var itemWasVisibleBefore: Bool {
            guard
                let itemIdentifier = itemIdentifier(for: itemPath, at: .afterUpdate),
                let initialIndexPath = self.itemPath(by: itemIdentifier, at: .beforeUpdate),
                let item = item(for: initialIndexPath, at: .beforeUpdate),
                item.calculatedOnce == true,
                let itemFrame = self.itemFrame(for: initialIndexPath, at: .beforeUpdate, isFinal: false, additionalAttributes: additionalAttributes),
                itemFrame.intersects(additionalAttributes.visibleBounds.offsetBy(dx: 0, dy: -totalProposedCompensatingOffset))
            else {
                return false
            }
            return true
        }
        var itemWillBeVisible: Bool {
            let offsetVisibleBounds = additionalAttributes.visibleBounds.offsetBy(dx: 0, dy: proposedCompensatingOffset + batchUpdateCompensatingOffset)
            if
                insertedIndexes.contains(itemPath.indexPath),
                let itemFrame = self.itemFrame(for: itemPath, at: state, isFinal: true, additionalAttributes: additionalAttributes),
                itemFrame.intersects(offsetVisibleBounds) {
                return true
            }
            if
                let itemIdentifier = itemIdentifier(for: itemPath, at: .afterUpdate),
                let initialIndexPath = self.itemPath(by: itemIdentifier, at: .beforeUpdate)?.indexPath,
                reloadedIndexes.contains(initialIndexPath),
                let itemFrame = self.itemFrame(for: itemPath, at: state, isFinal: true, additionalAttributes: additionalAttributes),
                itemFrame.intersects(offsetVisibleBounds) {
                return true
            }
            return false
        }

        return itemWillBeVisible || itemWasVisibleBefore
    }
}
// swiftlint:enable type_body_length
// swiftlint:enable file_length
