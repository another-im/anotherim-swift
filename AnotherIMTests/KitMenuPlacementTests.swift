import CoreGraphics
import XCTest
@testable import AnotherIM

/// Where a held row, or a message, and its menu stand.
final class KitMenuPlacementTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 60, width: 400, height: 740)
    private let panel = CGSize(width: 250, height: 300)

    /// a chat row at the list's foot stays under the finger, its menu over it; one past the room's foot goes up only
    /// until it is inside
    func testALowRowKeepsItsPlaceAndTheMenuOpensOverIt() {
        let whole = CGRect(x: 0, y: 700, width: 400, height: 76)
        XCTAssertEqual(
            KitMenuPlacement.place(source: whole, panel: panel, in: bounds, trailing: false, keepsLow: true),
            .init(sourceShift: 0, panelOrigin: CGPoint(x: 8, y: 392))
        )
        let past = CGRect(x: 0, y: 740, width: 400, height: 76)
        XCTAssertEqual(
            KitMenuPlacement.place(source: past, panel: panel, in: bounds, trailing: false, keepsLow: true),
            .init(sourceShift: -16, panelOrigin: CGPoint(x: 8, y: 416))
        )
    }

    /// a message past the room's foot goes up until the menu fits under it
    func testAMessagePastTheFootRisesForTheMenuUnderIt() {
        let past = CGRect(x: 100, y: 740, width: 280, height: 76)
        let place = KitMenuPlacement.place(source: past, panel: panel, in: bounds, trailing: true)
        XCTAssertEqual(place, .init(sourceShift: -324, panelOrigin: CGPoint(x: 130, y: 500)))
    }
}
