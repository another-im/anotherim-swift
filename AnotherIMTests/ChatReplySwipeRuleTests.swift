import XCTest
@testable import AnotherIM

final class ChatReplySwipeRuleTests: XCTestCase {
    func testALeftwardMoveTwiceAsFarAcrossAsAlongIsASwipe() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -6, down: 0), .swipe)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -9, down: 4), .swipe)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -9, down: -4), .swipe)
    }

    func testAMoveAlongTheListIsNotASwipe() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: 0, down: 3), .notASwipe)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -2, down: -6), .notASwipe)
    }

    func testARightwardMoveIsNotASwipe() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: 3, down: 0), .notASwipe)
    }

    func testADiagonalWaitsAndThenIsTheLists() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -5, down: 4), .undecided)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -11, down: 9), .notASwipe, "a jerk across and along scrolls, it does not swipe")
    }

    func testAFingerThatHasNotMovedIsUndecided() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: 0, down: 0), .undecided)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -2, down: 1), .undecided)
    }
}
