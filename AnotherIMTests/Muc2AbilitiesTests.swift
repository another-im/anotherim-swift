@testable import AnotherIM
import XCTest

final class Muc2AbilitiesTests: XCTestCase {
    func testAdministratorHoldsEveryPermissionAndUnknownIsNo() {
        let admin = Muc2Abilities(allow: ["administrator"], isOwner: false, keepsDefaults: false)
        XCTAssertTrue(admin.can("manage-hats"))
        let none = Muc2Abilities(allow: [], isOwner: false, keepsDefaults: true)
        XCTAssertFalse(none.can("invite"))
        XCTAssertFalse(none.opensSettings)
    }

    func testSettingsOpenForTheRoomOrForItsDefaultsAlone() {
        XCTAssertTrue(Muc2Abilities(allow: ["manage-room"], isOwner: false, keepsDefaults: false).opensSettings)
        let channels = Muc2Abilities(allow: ["manage-channels"], isOwner: false, keepsDefaults: false)
        XCTAssertFalse(channels.opensSettings, "no defaults to edit, nothing of the room's own")
        let withDefaults = Muc2Abilities(allow: ["manage-channels"], isOwner: false, keepsDefaults: true)
        XCTAssertTrue(withDefaults.opensSettings)
        XCTAssertTrue(withDefaults.editsDefaults)
    }
}
