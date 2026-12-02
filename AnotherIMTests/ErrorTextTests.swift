@testable import AnotherIM
import XCTest

final class ErrorTextTests: XCTestCase {
    private struct Plain: LocalizedError {
        var errorDescription: String? { "its own words" }
    }

    func testEveryKindOfErrorIsShownTheSameWay() {
        XCTAssertEqual(ErrorText.message(TackyError.backend("item-not-found")), "item-not-found")
        XCTAssertEqual(ErrorText.message(TackyError.timeout(module: "muc", method: "join")), "No reply to muc join.")
        XCTAssertEqual(ErrorText.message(XMPPError.offline), "Not connected.")
        XCTAssertEqual(ErrorText.message(Plain()), "its own words")
    }
}
