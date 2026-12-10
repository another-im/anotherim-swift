@testable import AnotherIM
import XCTest

final class Muc2ChannelNotifyTests: XCTestCase {
    func testLevelsAndHatsInWords() {
        XCTAssertEqual(Muc2Level.shown("presence"), "all")
        XCTAssertEqual(Muc2Level.shown("mentions"), "mentions")
        XCTAssertEqual(Muc2Level.shown(nil), "none")
        XCTAssertEqual(Muc2Hat.title("https://ns.another.im/mux/hat/everyone"), "Everyone")
        XCTAssertEqual(Muc2Hat.title("https://club.example/hats#editors"), "editors")
    }
}
