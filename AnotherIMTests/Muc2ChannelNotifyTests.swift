@testable import AnotherIM
import XCTest

final class Muc2ChannelNotifyTests: XCTestCase {
    func testLevelsAndHatsInWords() {
        XCTAssertEqual(Muc2ChannelNotifySheet.shown("presence"), "all")
        XCTAssertEqual(Muc2ChannelNotifySheet.shown("mentions"), "mentions")
        XCTAssertEqual(Muc2ChannelNotifySheet.shown(nil), "none")
        XCTAssertEqual(Muc2ChannelNotifySheet.hatTitle("https://ns.another.im/mux/hat/everyone"), "Everyone")
        XCTAssertEqual(Muc2ChannelNotifySheet.hatTitle("https://club.example/hats#editors"), "editors")
    }
}
