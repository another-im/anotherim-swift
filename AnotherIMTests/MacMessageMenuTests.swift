import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The mac's right click menu at the pointer, and the keys that walk its lines.
@MainActor
final class MacMessageMenuTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 40, width: 800, height: 600)
    private let panel = CGSize(width: 250, height: 300)

    func testTheRightClickMenuOpensDownAndRightOfThePointerAndTheRowStays() {
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 100, y: 120), panel: panel, in: bounds)
        XCTAssertEqual(place, .init(sourceShift: 0, panelOrigin: CGPoint(x: 100, y: 120)))
    }

    func testNearTheCornerTheMenuOpensUpAndLeftOfThePointer() {
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 700, y: 560), panel: panel, in: bounds)
        XCTAssertEqual(place.panelOrigin, CGPoint(x: 450, y: 260))
        XCTAssertEqual(place.sourceShift, 0)
    }

    func testAMenuTallerThanTheRoomOnEitherSideStaysInTheWindow() {
        let tall = CGSize(width: 250, height: 500)
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 10, y: 300), panel: tall, in: bounds)
        XCTAssertEqual(place.panelOrigin, CGPoint(x: 10, y: 40))
    }

    func testTheArrowsWalkTheLinesThatActRoundFromTheEnd() {
        let entries: [KitMenuEntry] = [
            .custom("reactions", AnyView(EmptyView())),
            .separator("head"),
            .item(KitMenuItem(id: "reply", title: "Reply")),
            .note("error", "failed"),
            .item(KitMenuItem(id: "off", title: "Off", isEnabled: false)),
            .item(KitMenuItem(id: "delete", title: "Delete", role: .destructive))
        ]
        let ids = KitMenuPanel.lines(entries).map(\.id)
        XCTAssertEqual(ids, ["reply", "delete"])
        XCTAssertEqual(KitMenuPanel.step(ids, from: nil, down: true), "reply")
        XCTAssertEqual(KitMenuPanel.step(ids, from: nil, down: false), "delete")
        XCTAssertEqual(KitMenuPanel.step(ids, from: "reply", down: true), "delete")
        XCTAssertEqual(KitMenuPanel.step(ids, from: "delete", down: true), "reply")
        XCTAssertEqual(KitMenuPanel.step(ids, from: "reply", down: false), "delete")
        XCTAssertNil(KitMenuPanel.step([], from: nil, down: true))
    }
}
