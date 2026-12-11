@testable import AnotherIM
import XCTest

/// The reply swipe's rule (style guide 4б): leftward and twice as far across as along is a swipe, rightward is
/// back's, steep is the list's, and a move undecided past its reach is the list's.
final class ChatReplySwipeRuleTests: XCTestCase {
    func testALeftwardFlatMoveIsASwipe() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -12, down: 3), .swipe)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -30, down: -14), .swipe)
    }

    func testARightwardMoveIsNeverASwipe() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: 3, down: 0), .notASwipe)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: 40, down: 1), .notASwipe)
    }

    func testASteepMoveIsTheLists() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -3, down: 9), .notASwipe)
    }

    func testBetweenTheTwoItWaitsThenGivesUp() {
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -6, down: 4), .undecided)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -14, down: 9), .notASwipe)
        XCTAssertEqual(ChatReplySwipeRule.verdict(right: -1, down: 1), .undecided)
    }

    func testTheRowGoesNoFartherThanItsTravel() {
        XCTAssertEqual(ChatReplySwipeRule.offset(20), -20)
        XCTAssertEqual(ChatReplySwipeRule.offset(200), -ChatReplySwipeRule.travel)
        XCTAssertEqual(ChatReplySwipeRule.offset(-5), 0)
    }
}
