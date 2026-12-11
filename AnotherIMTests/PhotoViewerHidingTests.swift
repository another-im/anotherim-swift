@testable import AnotherIM
import XCTest

@MainActor
final class PhotoViewerHidingTests: XCTestCase {
    func testHidesAndShowsWhileTheViewerIsOpen() {
        var calls: [Bool] = []
        let hiding = PhotoViewerHiding { calls.append($0) }
        hiding.hide(true)
        hiding.hide(true)
        hiding.hide(false)
        XCTAssertEqual(calls, [true, false])
        XCTAssertFalse(hiding.isHidden)
    }

    func testReleaseShowsTheBubbleEvenWhenNeverHidden() {
        var calls: [Bool] = []
        let hiding = PhotoViewerHiding { calls.append($0) }
        hiding.hide(true)
        hiding.release()
        XCTAssertEqual(calls, [true, false])
        XCTAssertFalse(hiding.isHidden)
        XCTAssertTrue(hiding.isReleased)
    }

    func testNothingHidesTheBubbleAgainOnceReleased() {
        var calls: [Bool] = []
        let hiding = PhotoViewerHiding { calls.append($0) }
        hiding.release()
        hiding.hide(true)
        XCTAssertEqual(calls, [false])
        XCTAssertFalse(hiding.isHidden)
    }

    func testAReleaseAfterAReleaseStillShows() {
        var calls: [Bool] = []
        let hiding = PhotoViewerHiding { calls.append($0) }
        hiding.hide(true)
        hiding.release()
        hiding.release()
        XCTAssertEqual(calls, [true, false, false])
    }
}
