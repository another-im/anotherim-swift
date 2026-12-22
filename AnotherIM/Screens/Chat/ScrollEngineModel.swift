import CoreGraphics
import Foundation

// The chat list's arithmetic, with no UIKit in it: where the rows sit
// (`ScrollEngineRows`), where the reader is and how to put them back there
// (`ScrollEngineAnchor`), and what changed between two lists of rows
// (`ScrollEngineDiff`). `ScrollEngineLayout` and `ScrollEngineCoordinator`
// are thin over these, and the tests drive these directly.

/// The list's window onto its content: the content offset, the bounds
/// height and the adjusted insets, in content coordinates.
struct ScrollEngineViewport: Equatable {
    var offsetY: CGFloat
    var height: CGFloat
    var insetTop: CGFloat
    var insetBottom: CGFloat

    /// The content edge under the top bar.
    var visibleTop: CGFloat { offsetY + insetTop }
    /// The content edge over the composer.
    var visibleBottom: CGFloat { offsetY + height - insetBottom }
    /// What the rows can fill between the two.
    var visibleHeight: CGFloat { max(0, height - insetTop - insetBottom) }
    /// The offset of the content's top.
    var minOffset: CGFloat { -insetTop }
}

/// Where the reader is, kept across a change of the rows or the viewport.
enum ScrollEngineAnchor: Equatable {
    /// At the newest row: stays there, whatever lands.
    case bottom
    /// Reading: the row under the viewport's top edge, and where its top
    /// sits relative to that edge (at or above it, so zero or negative).
    case row(index: Int, offset: CGFloat)
}

/// The rows' heights and places, top to bottom. A row's height is an
/// estimate until a cell has measured it (`measured`); the content's
/// height is the sum, plus the room above the rows when they are shorter
/// than the viewport, so a short chat hangs from the composer rather than
/// the top bar.
struct ScrollEngineRows {
    /// How close to the end counts as at the bottom.
    static let bottomTolerance: CGFloat = 20

    private(set) var heights: [CGFloat] = []
    private(set) var measured: [Bool] = []
    /// `tops[i]` is the sum of the heights before row `i`; `tops.count ==
    /// heights.count + 1`, valid below `validTops`.
    private var tops: [CGFloat] = [0]
    private var validTops = 1

    var count: Int { heights.count }
    var isEmpty: Bool { heights.isEmpty }

    /// The rows' own height, the gap above them aside.
    var rowsHeight: CGFloat {
        mutating get {
            top(of: heights.count)
        }
    }

    // MARK: Changing the rows

    /// Every row anew.
    mutating func replace(heights: [CGFloat], measured: [Bool]) {
        precondition(heights.count == measured.count)
        self.heights = heights
        self.measured = measured
        tops = [0]
        tops.reserveCapacity(heights.count + 1)
        validTops = 1
    }

    /// `diff` applied: the deleted rows leave, the inserted ones come in
    /// with the given heights (`inserted` is one per `diff.inserts`, in
    /// order). The reconfigured rows keep their heights: the ones on
    /// screen are measured by the coordinator once their new content is
    /// in their cells, the others through `invalidateMeasurement(at:)`.
    mutating func apply(_ diff: ScrollEngineDiff, inserted: [(height: CGFloat, measured: Bool)]) {
        precondition(inserted.count == diff.inserts.count)
        let newCount = heights.count - diff.deletes.count + diff.inserts.count
        var newHeights: [CGFloat] = []
        var newMeasured: [Bool] = []
        newHeights.reserveCapacity(newCount)
        newMeasured.reserveCapacity(newCount)
        var deletes = diff.deletes[...]
        var inserts = diff.inserts[...]
        var insertedRows = inserted[...]
        var old = 0
        for index in 0 ..< newCount {
            if let next = inserts.first, next == index {
                inserts.removeFirst()
                let row = insertedRows.removeFirst()
                newHeights.append(row.height)
                newMeasured.append(row.measured)
                continue
            }
            while let gone = deletes.first, gone == old {
                deletes.removeFirst()
                old += 1
            }
            newHeights.append(heights[old])
            newMeasured.append(measured[old])
            old += 1
        }
        replace(heights: newHeights, measured: newMeasured)
    }

    /// The row's height is an estimate again: measured when it shows.
    mutating func invalidateMeasurement(at index: Int) {
        guard index >= 0, index < measured.count else { return }
        measured[index] = false
    }

    /// A row measured: its height taken, the rows below it moved. Answers
    /// how much taller it became.
    @discardableResult
    mutating func setHeight(_ height: CGFloat, at index: Int) -> CGFloat {
        let delta = height - heights[index]
        heights[index] = height
        measured[index] = true
        validTops = min(validTops, index + 1)
        return delta
    }

    /// Every height an estimate again (the width or the type size changed):
    /// kept as the estimate, so the rows stay about where they were.
    mutating func invalidateMeasurements() {
        for index in measured.indices {
            measured[index] = false
        }
    }

    // MARK: Reading the rows

    /// The top of row `index`, or of the end when `index == count`.
    mutating func top(of index: Int) -> CGFloat {
        if validTops <= index {
            if tops.count < heights.count + 1 {
                tops.append(contentsOf: repeatElement(0, count: heights.count + 1 - tops.count))
            }
            for row in (validTops - 1) ..< index {
                tops[row + 1] = tops[row] + heights[row]
            }
            validTops = index + 1
        }
        return tops[index]
    }

    /// The row's frame, the gap above the rows not counted.
    mutating func rowFrame(at index: Int) -> CGRect {
        CGRect(x: 0, y: top(of: index), width: 0, height: heights[index])
    }

    /// The row at `y` (the gap above the rows not counted); the first row
    /// above the content, the last below it. `nil` with no rows.
    mutating func index(at y: CGFloat) -> Int? {
        guard !heights.isEmpty else { return nil }
        _ = top(of: heights.count)
        var low = 0
        var high = heights.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if tops[mid] <= y {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    // MARK: Geometry with the viewport

    /// What is above the rows when they do not fill the viewport.
    mutating func topGap(in viewport: ScrollEngineViewport) -> CGFloat {
        max(0, viewport.visibleHeight - rowsHeight)
    }

    mutating func contentHeight(in viewport: ScrollEngineViewport) -> CGFloat {
        rowsHeight + topGap(in: viewport)
    }

    /// The row's frame in content coordinates, the gap above counted.
    mutating func frame(at index: Int, in viewport: ScrollEngineViewport) -> CGRect {
        rowFrame(at: index).offsetBy(dx: 0, dy: topGap(in: viewport))
    }

    /// The rows meeting `rect`, in order.
    mutating func indices(in rect: CGRect, viewport: ScrollEngineViewport) -> Range<Int> {
        guard !heights.isEmpty else { return 0 ..< 0 }
        let gap = topGap(in: viewport)
        guard let first = index(at: rect.minY - gap), let last = index(at: rect.maxY - gap) else { return 0 ..< 0 }
        let firstShown = rowFrame(at: first).maxY + gap > rect.minY ? first : min(first + 1, heights.count)
        let lastShown = rowFrame(at: last).minY + gap < rect.maxY ? last + 1 : last
        return firstShown ..< max(firstShown, lastShown)
    }

    /// The rows between the bars, once each is measured: an estimate puts a row where it is not.
    mutating func shown(in viewport: ScrollEngineViewport) -> Range<Int>? {
        let band = CGRect(x: 0, y: viewport.visibleTop, width: 1, height: viewport.visibleHeight)
        let range = indices(in: band, viewport: viewport)
        return range.allSatisfy { measured[$0] } ? range : nil
    }

    /// The offset of the newest row's end, never above the content's top.
    mutating func bottomOffset(in viewport: ScrollEngineViewport) -> CGFloat {
        max(viewport.minOffset, contentHeight(in: viewport) - viewport.height + viewport.insetBottom)
    }

    mutating func isAtBottom(_ viewport: ScrollEngineViewport) -> Bool {
        contentHeight(in: viewport) - viewport.visibleBottom <= Self.bottomTolerance
    }

    /// Where the reader is now. `allowBottom` false names the row even at
    /// the bottom: a finger on the list is not pulled to the end. A row
    /// `passing` says is not read (a day separator) is passed over for the
    /// one below it when there is one in view: a page landing above
    /// keeps the message read in place, and the separator moves up with it.
    mutating func anchor(
        in viewport: ScrollEngineViewport,
        allowBottom: Bool = true,
        passing: (Int) -> Bool = { _ in false }
    ) -> ScrollEngineAnchor {
        guard !heights.isEmpty else { return .bottom }
        if allowBottom, isAtBottom(viewport) { return .bottom }
        let gap = topGap(in: viewport)
        guard var index = index(at: viewport.visibleTop - gap) else { return .bottom }
        while passing(index), index + 1 < heights.count, rowFrame(at: index + 1).minY + gap < viewport.visibleBottom {
            index += 1
        }
        return .row(index: index, offset: rowFrame(at: index).minY + gap - viewport.visibleTop)
    }

    /// The offset that puts the reader back at `anchor`; `nil` for a row
    /// that is gone. `clamped` keeps it within the content, which a
    /// finger past the ends must not be.
    mutating func offset(restoring anchor: ScrollEngineAnchor, in viewport: ScrollEngineViewport, clamped: Bool = true) -> CGFloat? {
        switch anchor {
        case .bottom:
            return bottomOffset(in: viewport)

        case .row(let index, let offset):
            guard index >= 0, index < heights.count else { return nil }
            let wanted = frame(at: index, in: viewport).minY - offset - viewport.insetTop
            guard clamped else { return wanted }
            return min(max(wanted, viewport.minOffset), bottomOffset(in: viewport))
        }
    }
}

/// What changed from one list of rows to the next, for one batch update:
/// the rows gone (indices in the old list), the rows new (indices in the
/// new list), and the rows kept whose content differs (indices in the new
/// list). Rows are matched by id, in order; both lists are in the same
/// order (a chat's rows are by time), so every row kept is found.
struct ScrollEngineDiff: Equatable {
    var deletes: [Int] = []
    var inserts: [Int] = []
    var reconfigures: [Int] = []
    /// How many rows the new list has.
    var newCount = 0

    var isEmpty: Bool { deletes.isEmpty && inserts.isEmpty && reconfigures.isEmpty }
    var changesRows: Bool { !deletes.isEmpty || !inserts.isEmpty }

    /// Whether every old row is kept and the new ones are all at the end.
    var isAppendOnly: Bool {
        guard deletes.isEmpty, let first = inserts.first else { return false }
        return inserts.count == newCount - first
    }

    static func compute<Item: Identifiable & Equatable>(old: [Item], new: [Item]) -> ScrollEngineDiff {
        var diff = ScrollEngineDiff()
        diff.newCount = new.count
        // The usual update keeps the old rows where they are and adds at
        // the end (a live row), or in front (a page): no table needed. A
        // row kept as it was is equal before its id is spelt out, which
        // is what an id costs.
        let prefix = commonPrefix(old, new, reconfigures: &diff.reconfigures)
        if prefix == old.count {
            diff.inserts = Array(old.count ..< new.count)
            return diff
        }
        let suffix = commonSuffix(old, new, limit: min(old.count, new.count) - prefix)
        if prefix + suffix == old.count {
            diff.inserts = Array(prefix ..< new.count - suffix)
            diff.reconfigures += (0 ..< suffix).filter { old[old.count - suffix + $0] != new[new.count - suffix + $0] }.map { new.count - suffix + $0 }
            return diff
        }
        // Rows gone from the middle, or several things at once: match by
        // id in order.
        diff.reconfigures.removeAll()
        var oldIndex: [Item.ID: Int] = [:]
        oldIndex.reserveCapacity(old.count)
        for (index, item) in old.enumerated() {
            oldIndex[item.id] = index
        }
        var lastMatched = -1
        for (index, item) in new.enumerated() {
            if let at = oldIndex[item.id], at > lastMatched {
                for gone in (lastMatched + 1) ..< at {
                    diff.deletes.append(gone)
                }
                lastMatched = at
                if old[at] != item { diff.reconfigures.append(index) }
            } else {
                diff.inserts.append(index)
            }
        }
        if lastMatched + 1 < old.count {
            diff.deletes.append(contentsOf: (lastMatched + 1) ..< old.count)
        }
        return diff
    }

    /// How many rows both lists start with, by id; the ones among them
    /// whose content differs are added to `reconfigures`.
    private static func commonPrefix<Item: Identifiable & Equatable>(_ old: [Item], _ new: [Item], reconfigures: inout [Int]) -> Int {
        var count = 0
        let limit = min(old.count, new.count)
        while count < limit {
            if old[count] != new[count] {
                guard old[count].id == new[count].id else { break }
                reconfigures.append(count)
            }
            count += 1
        }
        return count
    }

    private static func commonSuffix<Item: Identifiable>(_ old: [Item], _ new: [Item], limit: Int) -> Int {
        var count = 0
        while count < limit, old[old.count - 1 - count].id == new[new.count - 1 - count].id {
            count += 1
        }
        return count
    }
}
