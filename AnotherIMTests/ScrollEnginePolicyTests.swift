import Foundation
import XCTest
@testable import AnotherIM

/// ScrollEngine's update policy and content diff (GROUPCHATS-SPEC.md §0): the
/// rules seamless scrolling stands on, pinned down so group chat work cannot
/// shift them unnoticed.
final class ScrollEnginePolicyTests: XCTestCase {
    func testAPageAboveIsAPrependAndKeepsThePosition() {
        let policy = ScrollEngineDataUpdatePolicy.resolve(sourceIDs: ["c", "d"], targetIDs: ["a", "b", "c", "d"], wasAtBottom: false, isUserScrolling: false)
        XCTAssertTrue(policy.didPrependAtTop)
        XCTAssertFalse(policy.shouldStickToBottom)
        XCTAssertTrue(policy.shouldKeepPosition)
    }

    func testANewRowAtTheBottomSticksOnlyForAReaderAtTheBottom() {
        let atBottom = ScrollEngineDataUpdatePolicy.resolve(sourceIDs: ["a", "b"], targetIDs: ["a", "b", "c"], wasAtBottom: true, isUserScrolling: false)
        XCTAssertTrue(atBottom.shouldStickToBottom)
        XCTAssertFalse(atBottom.didPrependAtTop)
        XCTAssertFalse(atBottom.shouldKeepPosition)

        let reading = ScrollEngineDataUpdatePolicy.resolve(sourceIDs: ["a", "b"], targetIDs: ["a", "b", "c"], wasAtBottom: false, isUserScrolling: false)
        XCTAssertFalse(reading.shouldStickToBottom, "a reader in the middle stays put")
        XCTAssertTrue(reading.shouldKeepPosition)
    }

    func testAFingerOnTheListWinsOverEverything() {
        let policy = ScrollEngineDataUpdatePolicy.resolve(sourceIDs: ["a"], targetIDs: ["a", "b"], wasAtBottom: true, isUserScrolling: true)
        XCTAssertFalse(policy.shouldStickToBottom)
        XCTAssertFalse(policy.shouldKeepPosition)
    }

    func testAnEditInPlaceIsNeitherPrependNorStick() {
        let policy = ScrollEngineDataUpdatePolicy.resolve(sourceIDs: ["a", "b"], targetIDs: ["a", "b"], wasAtBottom: true, isUserScrolling: false)
        XCTAssertFalse(policy.didPrependAtTop)
        XCTAssertFalse(policy.shouldStickToBottom)
        XCTAssertTrue(policy.shouldKeepPosition)
    }

    func testARemovalIsNotAPrepend() {
        let policy = ScrollEngineDataUpdatePolicy.resolve(sourceIDs: ["a", "b", "c"], targetIDs: ["b", "c"], wasAtBottom: false, isUserScrolling: false)
        XCTAssertFalse(policy.didPrependAtTop)
        XCTAssertTrue(policy.shouldKeepPosition)
    }

    func testContentVersionsNameOnlyTheRowsThatMoved() {
        let changed = ScrollEngineContentUpdate.changedIDs(source: ["a": 1, "b": 1], target: ["a": 1, "b": 2, "c": 1], itemIDs: ["a", "b"])
        XCTAssertEqual(changed, ["b"], "c is not drawn yet")
        XCTAssertEqual(ScrollEngineContentUpdate.changedIDs(source: [:], target: ["a": 0], itemIDs: ["a"]), [], "0 and absent are the same version")
        XCTAssertEqual(ScrollEngineContentUpdate.changedIDs(source: ["a": 3], target: [:], itemIDs: ["a"]), ["a"])
    }
}
