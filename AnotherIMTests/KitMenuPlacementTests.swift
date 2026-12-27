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

    /// a bar's tab, its foot under the room's: the room taken with the tab leaves it still, the menu right over it
    func testATabOfABarDoesNotMove() {
        let tab = CGRect(x: 48, y: 760, width: 76, height: 56)
        XCTAssertEqual(
            KitMenuPlacement.place(source: tab, panel: panel, in: bounds.union(tab), trailing: false),
            .init(sourceShift: 0, panelOrigin: CGPoint(x: 48, y: 452))
        )
    }

    /// a message past the room's foot goes up until the menu fits under it
    func testAMessagePastTheFootRisesForTheMenuUnderIt() {
        let past = CGRect(x: 100, y: 740, width: 280, height: 76)
        let place = KitMenuPlacement.place(source: past, panel: panel, in: bounds, trailing: true)
        XCTAssertEqual(place, .init(sourceShift: -324, panelOrigin: CGPoint(x: 130, y: 500)))
    }

    private let bar = CGSize(width: 324, height: 52)

    /// the reactions stand right over the message, the panel under it or, at the foot, over them; the message by the
    /// top goes down for them
    func testTheBarStandsOnTheMessageWhereverThePanelIs() {
        func place(_ y: CGFloat) -> KitMenuPlacement.Result {
            KitMenuPlacement.place(source: CGRect(x: 12, y: y, width: 280, height: 60), panel: panel, bar: bar, in: bounds, trailing: false)
        }
        XCTAssertEqual(place(300), .init(sourceShift: 0, panelOrigin: CGPoint(x: 12, y: 368), barOrigin: CGPoint(x: 12, y: 240)))
        XCTAssertEqual(place(70), .init(sourceShift: 50, panelOrigin: CGPoint(x: 12, y: 188), barOrigin: CGPoint(x: 12, y: 60)))
        XCTAssertEqual(place(700), .init(sourceShift: 0, panelOrigin: CGPoint(x: 12, y: 332), barOrigin: CGPoint(x: 12, y: 640)))
    }

    /// a message taller than the room: the reactions at the top, the message under them, the panel under it all
    func testATallMessageStandsUnderItsBarAndThePanelUnderIt() {
        let tall = CGRect(x: 12, y: -200, width: 280, height: 900)
        let place = KitMenuPlacement.place(source: tall, panel: panel, bar: bar, in: bounds, trailing: false)
        XCTAssertEqual(place, .init(sourceShift: 320, panelOrigin: CGPoint(x: 12, y: 1028), barOrigin: CGPoint(x: 12, y: 60)))
    }

    /// over a keyboard what is taller than the room opens at the menu's foot, or with its first line under the reactions
    /// when the menu alone is taller
    func testTheMenuOpensWholeWhereItFitsUnderTheBar() {
        func opening(_ height: CGFloat, _ panel: CGFloat) -> CGFloat {
            let panel = CGSize(width: 250, height: panel)
            let place = KitMenuPlacement.place(source: CGRect(x: 12, y: 300, width: 280, height: height), panel: panel, bar: bar, in: bounds, trailing: false)
            return KitMenuPlacement.opening(place, panel: panel, bar: bar, in: bounds)
        }
        XCTAssertEqual(opening(60, 300), 0)
        XCTAssertEqual(opening(400, 300), 28)
        XCTAssertEqual(opening(900, 300), 528)
        XCTAssertEqual(opening(60, 800), 68, "the menu's top right under the reactions")
    }

    /// the reactions opened over a message: the message moves only when they do not fit over it
    func testTheOpenBarMovesTheMessageOnlyWhenItMust() {
        let open = CGSize(width: 324, height: 380)
        let low = KitMenuPlacement.place(source: CGRect(x: 12, y: 600, width: 280, height: 60), panel: .zero, bar: open, in: bounds, trailing: false)
        XCTAssertEqual(low.sourceShift, 0)
        XCTAssertEqual(low.barOrigin, CGPoint(x: 12, y: 212))
        let high = KitMenuPlacement.place(source: CGRect(x: 12, y: 300, width: 280, height: 60), panel: .zero, bar: open, in: bounds, trailing: false)
        XCTAssertEqual(high.sourceShift, 148)
        XCTAssertEqual(high.barOrigin, CGPoint(x: 12, y: 60))
    }

    /// who saw a message, shorter or taller than the menu it opened from: by the message, over it or under it
    func testALineOpenedOverTheRowStandsOnItStill() {
        func grown(_ y: CGFloat, _ height: CGFloat) -> CGFloat {
            KitMenuPlacement.grown(from: CGPoint(x: 12, y: y), panel: CGSize(width: 250, height: height), in: bounds, foot: 692).y
        }
        XCTAssertEqual(grown(332, 100), 592)
        XCTAssertEqual(grown(332, 400), 292)
        XCTAssertEqual(grown(332, 700), 60, "no higher than the room")
        XCTAssertEqual(grown(708, 60), 708, "under the row it keeps its corner")
        XCTAssertEqual(grown(708, 200), 600)
    }

    /// at the pointer the reactions head the panel, one block kept in the window
    func testAtThePointerTheBarHeadsThePanel() {
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 390, y: 700), panel: panel, bar: bar, in: bounds)
        XCTAssertEqual(place, .init(sourceShift: 0, panelOrigin: CGPoint(x: 66, y: 400), barOrigin: CGPoint(x: 66, y: 340)))
    }
}
