@testable import AnotherIM
import XCTest

final class Muc2InviteFormTests: XCTestCase {
    func testTheChoicesFollowThePolicy() {
        XCTAssertEqual(Muc2InviteFormModel.uses(0), [0, 1, 5, 25])
        XCTAssertEqual(Muc2InviteFormModel.uses(5), [1, 5])
        XCTAssertEqual(Muc2InviteFormModel.expiryTitle(Muc2InviteFormModel.longest, maxLife: 0), "Never")
        XCTAssertEqual(Muc2InviteFormModel.expiryTitle(Muc2InviteFormModel.longest, maxLife: 86_400), "Longest allowed")
    }

    func testALinkSaysHowMuchOfItIsUsed() {
        let bounded = TackyTypes.MuxInvite(fromWire: ["id": "a", "uses": 2, "uses_left": 3])
        XCTAssertEqual(Muc2InviteFormModel.usage(bounded), "2 of 5 used")
        let open = TackyTypes.MuxInvite(fromWire: ["id": "b", "uses": 4])
        XCTAssertEqual(Muc2InviteFormModel.usage(open), "4 uses")
    }
}
