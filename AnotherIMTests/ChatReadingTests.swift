import XCTest
@testable import AnotherIM

final class ChatReadingTests: XCTestCase {
    private func first(after point: Int64) -> Int64? {
        point < 30 ? point + 1 : nil
    }

    private func asked(_ point: Int64) -> ChatReading {
        var reading = ChatReading()
        reading.asking()
        reading.pointKnown(point)
        return reading
    }

    func testNothingIsPlacedBeforeTheReadPointIsKnown() {
        var reading = ChatReading()
        reading.asking()
        XCTAssertNil(reading.place(oldest: 1, olderExhausted: false, firstUnread: first))
        XCTAssertTrue(reading.isHeld)
    }

    func testTheLineGoesOverTheFirstUnreadRowAndReadingWaitsForTheLanding() {
        var reading = asked(10)
        XCTAssertEqual(reading.place(oldest: 1, olderExhausted: false, firstUnread: first), .line(11))
        XCTAssertEqual(reading.firstUnread, 11)
        XCTAssertNil(reading.readPoint)
        XCTAssertEqual(reading.visitReadPoint, 10, "kept for a refill")
        XCTAssertTrue(reading.isHeld)
        XCTAssertNil(reading.place(oldest: 1, olderExhausted: false, firstUnread: first), "placed once")
        XCTAssertTrue(reading.release(catchupBusy: false))
        XCTAssertFalse(reading.isHeld)
    }

    func testAReadPointWithNothingUnreadInTheWindowReleasesReading() {
        var reading = asked(40)
        XCTAssertEqual(reading.place(oldest: 1, olderExhausted: false, firstUnread: first), .release)
        XCTAssertNil(reading.firstUnread)
    }

    func testAPageShortOfTheReadPointSeeksItOnce() {
        var reading = asked(10)
        XCTAssertEqual(reading.place(oldest: 20, olderExhausted: false, firstUnread: first), .seek(10))
        XCTAssertNil(reading.firstUnread)
        reading.sought()
        // the oldest unread row the window has
        XCTAssertEqual(reading.place(oldest: 20, olderExhausted: false) { _ in 20 }, .line(20), "not sought twice")
    }

    func testAPageShortOfTheReadPointWithNothingOlderIsNotSought() {
        var reading = asked(10)
        XCTAssertEqual(reading.place(oldest: 20, olderExhausted: true) { _ in 20 }, .line(20))
    }

    func testACancelledSeekTakesTheLineWithIt() {
        var reading = asked(10)
        XCTAssertEqual(reading.place(oldest: 20, olderExhausted: false, firstUnread: first), .seek(10))
        reading.cancelled()
        XCTAssertTrue(reading.isHeld, "the seek is not asked yet: nothing to cancel")
        reading.sought()
        reading.cancelled()
        XCTAssertNil(reading.readPoint)
        XCTAssertNil(reading.visitReadPoint)
        XCTAssertFalse(reading.isHeld)
        XCTAssertNil(reading.place(oldest: 20, olderExhausted: false, firstUnread: first))
    }

    func testAJumpBeforeTheReadPointCameLeavesNoLine() {
        var reading = ChatReading()
        reading.asking()
        reading.jump()
        reading.pointKnown(10)
        XCTAssertEqual(reading.place(oldest: 1, olderExhausted: false, firstUnread: first), .release)
        XCTAssertNil(reading.firstUnread)
    }

    func testReadingDrawnUnderACatchupWaitsForTheRefill() {
        var reading = asked(10)
        reading.drawnUnder()
        _ = reading.place(oldest: 1, olderExhausted: false, firstUnread: first)
        XCTAssertFalse(reading.release(catchupBusy: true))
        XCTAssertTrue(reading.isHeld)
        XCTAssertTrue(reading.isHeldForCatchup)
        XCTAssertTrue(reading.release(catchupBusy: false), "the run is over")

        var refilling = asked(10)
        refilling.refillStarted()
        XCTAssertFalse(refilling.release(catchupBusy: false), "a refill out holds it too")
        refilling.refillEnded()
        XCTAssertTrue(refilling.takeCatchupHold())
        XCTAssertFalse(refilling.takeCatchupHold(), "taken once")
    }

    func testBackToTheNewestDropsTheCatchupHold() {
        var reading = asked(10)
        reading.drawnUnder()
        XCTAssertFalse(reading.release(catchupBusy: true))
        reading.backToNewest()
        XCTAssertFalse(reading.isHeld)
        XCTAssertFalse(reading.isHeldForCatchup)
        XCTAssertNil(reading.visitReadPoint)
    }

    func testTheLineGoesWithTheVisit() {
        var reading = asked(10)
        _ = reading.place(oldest: 1, olderExhausted: false, firstUnread: first)
        XCTAssertTrue(reading.dropLine())
        XCTAssertNil(reading.firstUnread)
        XCTAssertNil(reading.visitReadPoint)
        XCTAssertFalse(reading.dropLine())
    }
}
