@testable import AnotherIM
import XCTest

final class JIDTextTests: XCTestCase {
    func testAFullJIDIsTakenApartAsWritten() {
        XCTAssertEqual(JIDText.bare("Ann@Example.org/phone/2"), "Ann@Example.org")
        XCTAssertEqual(JIDText.resource("Ann@Example.org/phone/2"), "phone/2")
        XCTAssertEqual(JIDText.localpart("Ann@Example.org"), "Ann")
        XCTAssertEqual(JIDText.domain("Ann@Example.org"), "Example.org")
    }

    func testWhatIsMissingIsTheWholeOrNothing() {
        XCTAssertEqual(JIDText.bare("ann@example.org"), "ann@example.org")
        XCTAssertNil(JIDText.resource("ann@example.org"))
        XCTAssertNil(JIDText.resource("room@muc.example.org/"))
        XCTAssertEqual(JIDText.localpart("example.org"), "example.org")
        XCTAssertEqual(JIDText.domain("example.org"), "example.org")
        XCTAssertEqual(JIDText.bare(""), "")
    }
}
