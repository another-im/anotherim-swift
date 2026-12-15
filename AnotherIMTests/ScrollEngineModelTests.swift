import CoreGraphics
import Foundation
import XCTest
@testable import AnotherIM

/// The chat list's arithmetic (GROUPCHATS-SPEC.md §0): what a change of the
/// rows is, where the rows sit, where the reader is and how they are put
/// back there. The rules seamless scrolling stands on, pinned down so other
/// work cannot shift them unnoticed.
final class ScrollEngineModelTests: XCTestCase {
    private struct Row: Identifiable, Equatable {
        let id: String
        var body = ""
    }

    private func rows(_ ids: String...) -> [Row] { ids.map { Row(id: $0) } }

    // MARK: The diff

    func testAnArrivalAtTheEndIsAnAppend() {
        let diff = ScrollEngineDiff.compute(old: rows("a", "b"), new: rows("a", "b", "c"))
        XCTAssertEqual(diff.inserts, [2])
        XCTAssertEqual(diff.deletes, [])
        XCTAssertTrue(diff.isAppendOnly)
    }

    func testAPageAboveIsAPrepend() {
        let diff = ScrollEngineDiff.compute(old: rows("c", "d"), new: rows("a", "b", "c", "d"))
        XCTAssertEqual(diff.inserts, [0, 1])
        XCTAssertEqual(diff.deletes, [])
        XCTAssertFalse(diff.isAppendOnly)
    }

    func testAPageAboveAndARowBelowAtOnce() {
        let diff = ScrollEngineDiff.compute(old: rows("c", "d"), new: rows("a", "b", "c", "d", "e"))
        XCTAssertEqual(diff.inserts, [0, 1, 4])
        XCTAssertEqual(diff.deletes, [])
    }

    func testARemovalAndAnInsertionInTheMiddle() {
        let diff = ScrollEngineDiff.compute(old: rows("a", "b", "c", "d"), new: rows("a", "c", "x", "d"))
        XCTAssertEqual(diff.deletes, [1])
        XCTAssertEqual(diff.inserts, [2])
        XCTAssertEqual(diff.reconfigures, [])
    }

    func testAnEditInPlaceIsAReconfigureAlone() {
        let diff = ScrollEngineDiff.compute(old: rows("a", "b", "c"), new: [Row(id: "a"), Row(id: "b", body: "edited"), Row(id: "c")])
        XCTAssertEqual(diff.reconfigures, [1])
        XCTAssertFalse(diff.changesRows)
        XCTAssertFalse(diff.isEmpty)
    }

    func testTheSameRowsAreNoChange() {
        XCTAssertTrue(ScrollEngineDiff.compute(old: rows("a", "b"), new: rows("a", "b")).isEmpty)
        XCTAssertTrue(ScrollEngineDiff.compute(old: [Row](), new: [Row]()).isEmpty)
    }

    func testAWindowReplacedWholesale() {
        let diff = ScrollEngineDiff.compute(old: rows("a", "b"), new: rows("x", "y", "z"))
        XCTAssertEqual(diff.deletes, [0, 1])
        XCTAssertEqual(diff.inserts, [0, 1, 2])
        let emptied = ScrollEngineDiff.compute(old: rows("a", "b"), new: [])
        XCTAssertEqual(emptied.deletes, [0, 1])
        XCTAssertEqual(emptied.inserts, [])
    }

    func testAReconfigureAtTheEndNextToAnAppend() {
        // The live row's neighbour is redrawn with it (its place in the run changes).
        let diff = ScrollEngineDiff.compute(old: rows("a", "b"), new: [Row(id: "a"), Row(id: "b", body: "last of a run"), Row(id: "c")])
        XCTAssertEqual(diff.inserts, [2])
        XCTAssertEqual(diff.reconfigures, [1])
    }

    // MARK: The rows

    private func viewport(offset: CGFloat, height: CGFloat = 800, top: CGFloat = 100, bottom: CGFloat = 50) -> ScrollEngineViewport {
        ScrollEngineViewport(offsetY: offset, height: height, insetTop: top, insetBottom: bottom)
    }

    private func stack(_ heights: [CGFloat], measured: Bool = true) -> ScrollEngineRows {
        var rows = ScrollEngineRows()
        rows.replace(heights: heights, measured: Array(repeating: measured, count: heights.count))
        return rows
    }

    func testRowsStackAndAreFoundByOffset() {
        var rows = stack([10, 20, 30])
        XCTAssertEqual(rows.top(of: 0), 0)
        XCTAssertEqual(rows.top(of: 2), 30)
        XCTAssertEqual(rows.rowsHeight, 60)
        XCTAssertEqual(rows.index(at: -5), 0)
        XCTAssertEqual(rows.index(at: 29.9), 1)
        XCTAssertEqual(rows.index(at: 30), 2)
        XCTAssertEqual(rows.index(at: 1000), 2)
        // A viewport the rows fill exactly: no gap above them.
        let tight = ScrollEngineViewport(offsetY: 0, height: 60, insetTop: 0, insetBottom: 0)
        XCTAssertEqual(rows.indices(in: CGRect(x: 0, y: 5, width: 1, height: 30), viewport: tight), 0 ..< 3)
        XCTAssertEqual(rows.indices(in: CGRect(x: 0, y: 10, width: 1, height: 20), viewport: tight), 1 ..< 2)
        XCTAssertTrue(rows.indices(in: CGRect(x: 0, y: -100, width: 1, height: 50), viewport: tight).isEmpty)
        XCTAssertTrue(rows.indices(in: CGRect(x: 0, y: 500, width: 1, height: 50), viewport: tight).isEmpty)
    }

    func testAShortChatHangsFromTheBottom() {
        var rows = stack([100, 100])
        let viewport = viewport(offset: -100)
        XCTAssertEqual(rows.topGap(in: viewport), 450, "the viewport leaves 650 for rows; 200 are used")
        XCTAssertEqual(rows.contentHeight(in: viewport), 650)
        XCTAssertEqual(rows.frame(at: 0, in: viewport).minY, 450)
        XCTAssertEqual(rows.bottomOffset(in: viewport), -100, "nothing to scroll")
        XCTAssertTrue(rows.isAtBottom(viewport))
        XCTAssertEqual(rows.anchor(in: viewport), .bottom)
    }

    func testAHeightChangeMovesTheRowsBelowOnly() {
        var rows = stack([10, 20, 30], measured: false)
        XCTAssertEqual(rows.setHeight(50, at: 1), 30)
        XCTAssertTrue(rows.measured[1])
        XCTAssertFalse(rows.measured[0])
        XCTAssertEqual(rows.top(of: 1), 10)
        XCTAssertEqual(rows.top(of: 2), 60)
        XCTAssertEqual(rows.rowsHeight, 90)
    }

    func testApplyingADiffKeepsTheHeightsOfTheRowsKept() {
        var rows = stack([10, 20, 30])
        var diff = ScrollEngineDiff()
        diff.deletes = [1]
        diff.inserts = [0, 3]
        diff.reconfigures = [1]
        rows.apply(diff, inserted: [(5, false), (7, true)])
        XCTAssertEqual(rows.heights, [5, 10, 30, 7])
        XCTAssertEqual(rows.measured, [false, true, true, true], "the reconfigured row (10) keeps its height until measured again")
        rows.invalidateMeasurement(at: 1)
        XCTAssertEqual(rows.measured, [false, false, true, true])
    }

    func testTheRowsShownAreBetweenTheBarsAndMeasured() {
        var rows = stack(Array(repeating: 100, count: 20))
        // The bars leave 1300 to 1950: row 12 is under the top bar, row 19 starts above the composer.
        let reading = viewport(offset: 1200)
        XCTAssertEqual(rows.shown(in: reading), 13 ..< 20)
        rows.invalidateMeasurement(at: 12)
        rows.invalidateMeasurement(at: 0)
        XCTAssertEqual(rows.shown(in: reading), 13 ..< 20, "an estimate outside the bars does not count")
        rows.invalidateMeasurement(at: 15)
        XCTAssertNil(rows.shown(in: reading), "an estimate between the bars may be somewhere else")
        rows.setHeight(100, at: 15)
        XCTAssertEqual(rows.shown(in: reading), 13 ..< 20)
        var none = ScrollEngineRows()
        XCTAssertEqual(none.shown(in: reading), 0 ..< 0)
    }

    // MARK: The anchor

    func testAtTheBottomTheAnchorIsTheBottom() {
        var rows = stack(Array(repeating: 100, count: 20))
        // Content 2000; the viewport shows 650 of it; at the end the offset is 2000 - 800 + 50.
        let end = viewport(offset: 1250)
        XCTAssertEqual(rows.bottomOffset(in: end), 1250)
        XCTAssertEqual(rows.anchor(in: end), .bottom)
        XCTAssertEqual(rows.anchor(in: viewport(offset: 1235)), .bottom, "within the tolerance")
        XCTAssertEqual(rows.anchor(in: viewport(offset: 1200)), .row(index: 13, offset: 0), "row 13 starts at 1300, under the top edge at 1300")
        XCTAssertEqual(rows.anchor(in: viewport(offset: 1250), allowBottom: false), .row(index: 13, offset: -50), "a finger on the list is never at the bottom")
    }

    func testASeparatorUnderTheEdgeIsPassedOverForTheRowBelow() {
        var rows = stack([40, 100, 100, 100])
        // A viewport the rows fill: no gap above them.
        let viewport = ScrollEngineViewport(offsetY: 0, height: 340, insetTop: 0, insetBottom: 0)
        // Row 0 (a separator) is under the edge; the reader is on row 1.
        XCTAssertEqual(rows.anchor(in: viewport, allowBottom: false, passing: { $0 == 0 }), .row(index: 1, offset: 40))
        XCTAssertEqual(rows.anchor(in: viewport, allowBottom: false), .row(index: 0, offset: 0))
        // A separator alone in view stays the anchor, hanging 300 down.
        var one = stack([40])
        XCTAssertEqual(one.anchor(in: viewport, allowBottom: false, passing: { _ in true }), .row(index: 0, offset: 300))
    }

    func testARowAnchorIsRestoredWhereverItsRowWent() {
        var rows = stack(Array(repeating: 100, count: 20))
        let reading = viewport(offset: 460)
        let anchor = rows.anchor(in: reading)
        XCTAssertEqual(anchor, .row(index: 5, offset: -60), "row 5 starts at 500, 60 above the edge at 560")
        // Five rows of 80 land above: row 5 is row 10 at 900.
        var diff = ScrollEngineDiff()
        diff.inserts = [0, 1, 2, 3, 4]
        rows.apply(diff, inserted: Array(repeating: (80, false), count: 5))
        XCTAssertEqual(rows.offset(restoring: .row(index: 10, offset: -60), in: reading), 860, "the edge sits 60 into row 10")
        // A row above grows by 30: the reader follows it.
        rows.setHeight(110, at: 2)
        XCTAssertEqual(rows.offset(restoring: .row(index: 10, offset: -60), in: reading), 890)
        // The bottom is the bottom, however the rows changed.
        XCTAssertEqual(rows.offset(restoring: .bottom, in: reading), 2430 - 800 + 50)
    }

    func testARestoredOffsetStaysWithinTheContentUnlessAFingerHoldsIt() {
        var rows = stack([100, 100, 100])
        let viewport = viewport(offset: 0, height: 400, top: 20, bottom: 20)
        // 300 of rows in 360 of room: they hang 60 down; row 0 starts at 60.
        XCTAssertEqual(rows.offset(restoring: .row(index: 0, offset: 300), in: viewport), -20, "never above the top")
        XCTAssertEqual(rows.offset(restoring: .row(index: 0, offset: 300), in: viewport, clamped: false), -260)
        XCTAssertEqual(rows.offset(restoring: .row(index: 2, offset: -300), in: viewport), rows.bottomOffset(in: viewport), "never past the end")
        XCTAssertNil(rows.offset(restoring: .row(index: 9, offset: 0), in: viewport), "a row that is gone")
    }

    func testAnEmptyListHasNoRowsAndIsAtTheBottom() {
        var rows = ScrollEngineRows()
        XCTAssertTrue(rows.isEmpty)
        XCTAssertNil(rows.index(at: 0))
        XCTAssertEqual(rows.anchor(in: viewport(offset: 0)), .bottom)
        XCTAssertEqual(rows.bottomOffset(in: viewport(offset: 0)), -100)
    }
}
