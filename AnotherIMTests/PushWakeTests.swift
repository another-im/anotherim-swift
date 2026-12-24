import Foundation
import XCTest
@testable import AnotherIM

/// How long a background wake for a push that names no chat stays up.
@MainActor
final class PushWakeTests: XCTestCase {
    private func settle(limit: Duration = .seconds(5), isWanted: @MainActor () -> Bool = { true }, isSettled: @MainActor () async -> Bool) async -> Bool {
        await PushWake.settle(limit: limit, quiet: .milliseconds(30), step: .milliseconds(5), isWanted: isWanted, isSettled: isSettled)
    }

    func testItWaitsUntilTheAccountIsQuietForAWhile() async {
        // connected, then a catch-up starts, then it is over
        var asked = 0
        let settled = await settle {
            asked += 1
            return asked == 1 || asked > 4
        }
        XCTAssertTrue(settled)
        XCTAssertGreaterThan(asked, 5, "the first quiet moment is not enough")
    }

    func testItGivesUpWhenTheTimeRunsOut() async {
        let settled = await settle(limit: .milliseconds(40)) { false }
        XCTAssertFalse(settled)
    }

    func testItEndsWhenTheAppComesToTheFront() async {
        var asked = 0
        let settled = await settle(isWanted: { asked < 3 }, isSettled: {
            asked += 1
            return false
        })
        XCTAssertFalse(settled)
        XCTAssertEqual(asked, 3)
    }
}
