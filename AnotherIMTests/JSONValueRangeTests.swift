import XCTest
@testable import AnotherIM

/// Numbers a peer can put on the wire (a file share's `size`) never trap
/// when they do not fit: Swift's Double-to-integer conversion does.
final class JSONValueRangeTests: XCTestCase {
    func testAnOutOfRangeNumberIsNoInteger() {
        XCTAssertNil(JSONValue.number(1e20).int64)
        XCTAssertNil(JSONValue.number(-1e20).int64)
        XCTAssertNil(JSONValue.string("99999999999999999999").int64)
        XCTAssertNil(JSONValue.string("99999999999999999999").int)
        XCTAssertEqual(JSONValue.string("99999999999999999999").int64Value, 0)
    }

    func testNumbersInRangeStayAsTheyWere() {
        XCTAssertEqual(JSONValue.number(1_762_500_000_000_000).int64, 1_762_500_000_000_000)
        XCTAssertEqual(JSONValue.string("9223372036854775807").int64, Int64.max)
        XCTAssertEqual(JSONValue.string("42.0").int, 42)
    }
}
