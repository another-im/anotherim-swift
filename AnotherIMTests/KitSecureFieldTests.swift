import XCTest
@testable import AnotherIM

/// The password's eye: the first change after the dots come back over words typed while they showed.
final class KitSecureFieldTests: XCTestCase {
    private func resumed(_ old: String, _ new: String) -> String {
        KitSecureField<String>.resumed(old, new)
    }

    func testAKeyThatEmptiedTheFieldGoesAfterTheWords() {
        XCTAssertEqual(resumed("abc", "d"), "abcd")
    }

    func testADeleteThatEmptiedTheFieldTakesTheLastLetter() {
        XCTAssertEqual(resumed("abc", ""), "ab")
    }

    func testAChangeThatKeptTheWordsStandsAsItCame() {
        XCTAssertEqual(resumed("abc", "abcd"), "abcd")
    }

    func testAPasteThatEmptiedTheFieldGoesAfterTheWords() {
        XCTAssertEqual(resumed("abc", "xyz"), "abcxyz")
    }
}
