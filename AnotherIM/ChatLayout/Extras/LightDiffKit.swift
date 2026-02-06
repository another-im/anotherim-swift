import Foundation

// MARK: - Minimal diff protocols

protocol DiffableModel: Equatable {
    associatedtype DiffID: Hashable
    var diffID: DiffID { get }
    func isContentEqual(to other: Self) -> Bool
}

protocol DiffableSectionModel: DiffableModel {
    associatedtype Element: DiffableModel
    var elements: [Element] { get }
    init(source: Self, elements: [Element])
}

// MARK: - Index path surrogate used by UICollectionView extension

struct ElementPath: Hashable {
    let section: Int
    let element: Int
}

// MARK: - Changeset

struct Changeset<C> {
    let data: C

    var sectionDeleted: [Int] = []
    var sectionInserted: [Int] = []
    var sectionUpdated: [Int] = []
    var sectionMoved: [(Int, Int)] = []

    var elementDeleted: [ElementPath] = []
    var elementInserted: [ElementPath] = []
    var elementUpdated: [ElementPath] = []
    var elementMoved: [(ElementPath, ElementPath)] = []

    init(
        data: C,
        sectionDeleted: [Int] = [],
        sectionInserted: [Int] = [],
        sectionUpdated: [Int] = [],
        sectionMoved: [(Int, Int)] = [],
        elementDeleted: [ElementPath] = [],
        elementInserted: [ElementPath] = [],
        elementUpdated: [ElementPath] = [],
        elementMoved: [(ElementPath, ElementPath)] = []
    ) {
        self.data = data
        self.sectionDeleted = sectionDeleted
        self.sectionInserted = sectionInserted
        self.sectionUpdated = sectionUpdated
        self.sectionMoved = sectionMoved
        self.elementDeleted = elementDeleted
        self.elementInserted = elementInserted
        self.elementUpdated = elementUpdated
        self.elementMoved = elementMoved
    }

    var sectionChangeCount: Int {
        sectionDeleted.count + sectionInserted.count + sectionUpdated.count + sectionMoved.count
    }

    var elementChangeCount: Int {
        elementDeleted.count + elementInserted.count + elementUpdated.count + elementMoved.count
    }
}

// MARK: - StagedChangeset

struct StagedChangeset<C>: RandomAccessCollection, ExpressibleByArrayLiteral {
    typealias Element = Changeset<C>
    typealias Index = Int

    private var storage: [Changeset<C>]

    init(_ storage: [Changeset<C>] = []) {
        self.storage = storage
    }

    init(arrayLiteral elements: Changeset<C>...) {
        self.storage = elements
    }

    var startIndex: Int { storage.startIndex }
    var endIndex: Int { storage.endIndex }

    subscript(position: Int) -> Changeset<C> {
        storage[position]
    }

    var last: Changeset<C>? { storage.last }
    var isEmpty: Bool { storage.isEmpty }
    var count: Int { storage.count }
}

// MARK: - Diff calculation for [Section]

extension StagedChangeset {
    init<Element>(source: [Element], target: [Element])
    where C == [Element], Element: DiffableModel {
        let changesets = Self.makeSingleSectionChangesets(source: source, target: target)
        self.init(changesets)
    }

    private static func makeSingleSectionChangesets<Element>(
        source: [Element],
        target: [Element]
    ) -> [Changeset<[Element]>]
    where C == [Element], Element: DiffableModel {
        guard source != target else { return [] }

        let sourceIndexByID: [Element.DiffID: Int] = Dictionary(
            uniqueKeysWithValues: source.enumerated().map { ($0.element.diffID, $0.offset) }
        )
        let targetIndexByID: [Element.DiffID: Int] = Dictionary(
            uniqueKeysWithValues: target.enumerated().map { ($0.element.diffID, $0.offset) }
        )

        var deletedPaths: [ElementPath] = []
        for (sourceIndex, sourceElement) in source.enumerated()
        where targetIndexByID[sourceElement.diffID] == nil {
            deletedPaths.append(ElementPath(section: 0, element: sourceIndex))
        }

        var insertedPaths: [ElementPath] = []
        var updatedPaths: [ElementPath] = []

        for (targetIndex, targetElement) in target.enumerated() {
            guard let sourceIndex = sourceIndexByID[targetElement.diffID] else {
                insertedPaths.append(ElementPath(section: 0, element: targetIndex))
                continue
            }

            let sourceElement = source[sourceIndex]
            if !targetElement.isContentEqual(to: sourceElement) {
                updatedPaths.append(ElementPath(section: 0, element: targetIndex))
            }
        }

        // Stage 1: deletions
        var stages: [Changeset<[Element]>] = []
        if !deletedPaths.isEmpty {
            var dataAfterDeletes = source
            for deleted in deletedPaths.map(\.element).sorted(by: >)
            where dataAfterDeletes.indices.contains(deleted) {
                dataAfterDeletes.remove(at: deleted)
            }

            stages.append(
                Changeset(
                    data: dataAfterDeletes,
                    elementDeleted: deletedPaths
                )
            )
        }

        // Stage 2: insert + update
        if !insertedPaths.isEmpty || !updatedPaths.isEmpty {
            stages.append(
                Changeset(
                    data: target,
                    elementInserted: insertedPaths,
                    elementUpdated: updatedPaths
                )
            )
        }

        return stages
    }
}

// MARK: - Flatten If Possible

extension StagedChangeset {
    func flattenIfPossible() -> StagedChangeset {
        if
            count == 2,
            self[0].sectionChangeCount == 0,
            self[1].sectionChangeCount == 0,
            self[0].elementDeleted.count == self[0].elementChangeCount,
            self[1].elementInserted.count == self[1].elementChangeCount {
            return StagedChangeset(arrayLiteral: Changeset(
                data: self[1].data,
                elementDeleted: self[0].elementDeleted,
                elementInserted: self[1].elementInserted
            ))
        }
        return self
    }
}

// MARK: - Helper models

private struct SectionDiffResult {
    let deleted: [Int]
    let inserted: [Int]
    let updated: [Int]
    let moved: [(Int, Int)]
}

private struct ElementDiffResult {
    let deleted: [ElementPath]
    let inserted: [ElementPath]
    let updated: [ElementPath]
    let moved: [(ElementPath, ElementPath)]
}

// MARK: - Section-level diff

private extension StagedChangeset {
    static func indexByID<Section>(for sections: [Section]) -> [Section.DiffID: Int]
    where C == [Section], Section: DiffableSectionModel {
        Dictionary(uniqueKeysWithValues: sections.enumerated().map { (section) in
            (section.element.diffID, section.offset)
        })
    }

    static func computeSectionDiff<Section>(
        source: [Section],
        target: [Section],
        sourceSectionIndexByID: [Section.DiffID: Int],
        targetSectionIndexByID: [Section.DiffID: Int]
    ) -> SectionDiffResult
    where C == [Section], Section: DiffableSectionModel {
        let deletedSectionIndices = source.enumerated()
            .compactMap { (sourceEntry) -> Int? in
                targetSectionIndexByID[sourceEntry.element.diffID] == nil ? sourceEntry.offset : nil
            }

        let insertedSectionIndices = target.enumerated()
            .compactMap { (targetEntry) -> Int? in
                sourceSectionIndexByID[targetEntry.element.diffID] == nil ? targetEntry.offset : nil
            }

        var updatedSectionIndices: [Int] = []
        var movedSections: [(Int, Int)] = []

        for (targetIndex, targetSection) in target.enumerated() {
            guard let sourceIndex = sourceSectionIndexByID[targetSection.diffID] else { continue }
            let sourceSection = source[sourceIndex]

            if sourceIndex != targetIndex {
                movedSections.append((sourceIndex, targetIndex))
            }

            if !targetSection.isContentEqual(to: sourceSection) {
                updatedSectionIndices.append(targetIndex)
            }
        }

        return SectionDiffResult(
            deleted: deletedSectionIndices,
            inserted: insertedSectionIndices,
            updated: updatedSectionIndices,
            moved: movedSections
        )
    }
}

// MARK: - Element-level diff

private extension StagedChangeset {
    static func computeElementDiff<Section>(
        source: [Section],
        target: [Section],
        sourceSectionIndexByID: [Section.DiffID: Int],
        sectionDiff: SectionDiffResult
    ) -> ElementDiffResult
    where C == [Section], Section: DiffableSectionModel {
        let movedTargetSectionIndices = Set(sectionDiff.moved.map(\.1))
        let insertedTargetSectionIndices = Set(sectionDiff.inserted)
        let deletedSourceSectionIndices = Set(sectionDiff.deleted)

        var deletedElementPaths: [ElementPath] = []
        var insertedElementPaths: [ElementPath] = []
        var updatedElementPaths: [ElementPath] = []

        // Moves intentionally not generated: we prefer predictable batches (delete + insert).
        let movedElementPaths: [(ElementPath, ElementPath)] = []

        for (targetSectionIndex, targetSection) in target.enumerated()
        where
            !movedTargetSectionIndices.contains(targetSectionIndex) &&
            !insertedTargetSectionIndices.contains(targetSectionIndex) {
            guard
                let sourceSectionIndex = sourceSectionIndexByID[targetSection.diffID],
                sourceSectionIndex == targetSectionIndex,
                !deletedSourceSectionIndices.contains(sourceSectionIndex)
            else { continue }

            let sourceSection = source[sourceSectionIndex]
            computeElementDiffWithinSameSectionIndex(
                sourceSectionIndex: sourceSectionIndex,
                sourceElements: sourceSection.elements,
                targetSectionIndex: targetSectionIndex,
                targetElements: targetSection.elements,
                deletedElementPaths: &deletedElementPaths,
                insertedElementPaths: &insertedElementPaths,
                updatedElementPaths: &updatedElementPaths
            )
        }

        return ElementDiffResult(
            deleted: deletedElementPaths,
            inserted: insertedElementPaths,
            updated: updatedElementPaths,
            moved: movedElementPaths
        )
    }

    static func computeElementDiffWithinSameSectionIndex<Element: DiffableModel>(
        sourceSectionIndex: Int,
        sourceElements: [Element],
        targetSectionIndex: Int,
        targetElements: [Element],
        deletedElementPaths: inout [ElementPath],
        insertedElementPaths: inout [ElementPath],
        updatedElementPaths: inout [ElementPath]
    ) {
        let sourceElementIndexByID: [Element.DiffID: Int] = Dictionary(
            uniqueKeysWithValues: sourceElements.enumerated().map { (entry) in
                (entry.element.diffID, entry.offset)
            }
        )

        let targetElementIndexByID: [Element.DiffID: Int] = Dictionary(
            uniqueKeysWithValues: targetElements.enumerated().map { (entry) in
                (entry.element.diffID, entry.offset)
            }
        )

        for (sourceElementIndex, sourceElement) in sourceElements.enumerated()
        where targetElementIndexByID[sourceElement.diffID] == nil {
            deletedElementPaths.append(.init(section: sourceSectionIndex, element: sourceElementIndex))
        }

        for (targetElementIndex, targetElement) in targetElements.enumerated() {
            guard let sourceElementIndex = sourceElementIndexByID[targetElement.diffID] else {
                insertedElementPaths.append(.init(section: targetSectionIndex, element: targetElementIndex))
                continue
            }

            let sourceElement = sourceElements[sourceElementIndex]
            if !targetElement.isContentEqual(to: sourceElement) {
                updatedElementPaths.append(.init(section: targetSectionIndex, element: targetElementIndex))
            }
        }
    }
}

// MARK: - Deletion stage

private extension StagedChangeset {
    static func needsDeletionStage(sectionDiff: SectionDiffResult, elementDiff: ElementDiffResult) -> Bool {
        !sectionDiff.deleted.isEmpty || !elementDiff.deleted.isEmpty
    }

    static func hasSecondStageWork(sectionDiff: SectionDiffResult, elementDiff: ElementDiffResult) -> Bool {
        !sectionDiff.inserted.isEmpty ||
        !sectionDiff.updated.isEmpty ||
        !sectionDiff.moved.isEmpty ||
        !elementDiff.inserted.isEmpty ||
        !elementDiff.updated.isEmpty ||
        !elementDiff.moved.isEmpty
    }

    static func applyDeletions<Section>(
        source: [Section],
        sectionDeletedIndices: [Int],
        elementDeletedPaths: [ElementPath]
    ) -> [Section]
    where C == [Section], Section: DiffableSectionModel {
        var sectionsAfterDeletions = removeDeletedSections(
            from: source,
            deletedSectionIndices: sectionDeletedIndices
        )

        guard !elementDeletedPaths.isEmpty else { return sectionsAfterDeletions }

        let oldToNewSectionIndex = buildOldToNewSectionIndexMapping(
            sourceCount: source.count,
            deletedSectionIndices: Set(sectionDeletedIndices)
        )

        applyDeletedElements(
            into: &sectionsAfterDeletions,
            elementDeletedPaths: elementDeletedPaths,
            oldToNewSectionIndex: oldToNewSectionIndex
        )

        return sectionsAfterDeletions
    }

    static func removeDeletedSections<Section>(
        from source: [Section],
        deletedSectionIndices: [Int]
    ) -> [Section] {
        var sections = source
        for sectionIndex in deletedSectionIndices.sorted(by: >)
        where sections.indices.contains(sectionIndex) {
            sections.remove(at: sectionIndex)
        }
        return sections
    }

    static func buildOldToNewSectionIndexMapping(
        sourceCount: Int,
        deletedSectionIndices: Set<Int>
    ) -> [Int: Int] {
        var mapping: [Int: Int] = [:]
        mapping.reserveCapacity(sourceCount)

        var newSectionIndex = 0
        for oldSectionIndex in 0..<sourceCount
        where !deletedSectionIndices.contains(oldSectionIndex) {
            mapping[oldSectionIndex] = newSectionIndex
            newSectionIndex += 1
        }

        return mapping
    }

    static func applyDeletedElements<Section>(
        into sections: inout [Section],
        elementDeletedPaths: [ElementPath],
        oldToNewSectionIndex: [Int: Int]
    ) where Section: DiffableSectionModel {
        let deletedElementIndicesByOldSection: [Int: [Int]] = Dictionary(grouping: elementDeletedPaths, by: \.section)
            .mapValues { groupedPaths in groupedPaths.map(\.element) }

        for (oldSectionIndex, deletedElementIndices) in deletedElementIndicesByOldSection {
            guard
                let newSectionIndex = oldToNewSectionIndex[oldSectionIndex],
                sections.indices.contains(newSectionIndex)
            else { continue }

            let originalSection = sections[newSectionIndex]
            var elementsAfterDeletions = originalSection.elements

            for elementIndex in deletedElementIndices.sorted(by: >)
            where elementsAfterDeletions.indices.contains(elementIndex) {
                elementsAfterDeletions.remove(at: elementIndex)
            }

            sections[newSectionIndex] = Section(source: originalSection, elements: elementsAfterDeletions)
        }
    }
}
