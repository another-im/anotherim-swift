@testable import AnotherIM
import XCTest

final class Muc2InviteFormTests: XCTestCase {
    func testTheChoicesFollowThePolicy() {
        XCTAssertEqual(Muc2InviteForm.uses(0), [0, 1, 5, 25])
        XCTAssertEqual(Muc2InviteForm.uses(5), [1, 5])
        XCTAssertEqual(Muc2InviteForm.expiryTitle(Muc2InviteForm.longest, maxLife: 0), "Never")
        XCTAssertEqual(Muc2InviteForm.expiryTitle(Muc2InviteForm.longest, maxLife: 86_400), "Longest allowed")
    }

    func testALinkSaysHowMuchOfItIsUsed() {
        let bounded = TackyTypes.MuxInvite(fromWire: ["id": "a", "uses": 2, "uses_left": 3])
        XCTAssertEqual(Muc2InviteForm.usage(bounded), "2 of 5 used")
        let open = TackyTypes.MuxInvite(fromWire: ["id": "b", "uses": 4])
        XCTAssertEqual(Muc2InviteForm.usage(open), "4 uses")
    }

    func testALinkIsAskedAboutAtOnceWhenPastedAndAfterTheTypingWhenTyped() {
        let link = "xmpp:team@muc2.example?join;password=abc"
        XCTAssertEqual(Muc2Rules.previewPause(from: "", to: link), .zero)
        XCTAssertEqual(Muc2Rules.previewPause(from: link, to: link + "d"), .seconds(1))
        XCTAssertEqual(Muc2Rules.previewPause(from: link + "d", to: link), .seconds(1))
        XCTAssertNil(Muc2Rules.previewPause(from: "", to: "xmpp:team@muc2.example?join"))
        XCTAssertNil(Muc2Rules.previewPause(from: link, to: ""))
    }
}
