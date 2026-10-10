import Foundation
import XCTest
@testable import AnotherIM

/// The chat list's width on a desk (DesktopListWidth), anotherim-js's
/// pane-divider.ts rule for rule: `clampListWidth`, `minListWidth`, the
/// drag that starts over at a limit, and the width kept per device.
final class DesktopListWidthTests: XCTestCase {
    private let minimum = DesktopListWidth.minimum

    func testAWidthStaysBetweenTheLeastAndHalfTheWindow() {
        XCTAssertEqual(DesktopListWidth.clamp(500, window: 1000, minimum: minimum), 500)
        XCTAssertEqual(DesktopListWidth.clamp(700, window: 1000, minimum: minimum), 500)
        XCTAssertEqual(DesktopListWidth.clamp(10, window: 1000, minimum: minimum), minimum)
        XCTAssertEqual(DesktopListWidth.clamp(400.4, window: 1000, minimum: minimum), 400)
    }

    func testTheLeastWinsInAWindowUnderTwiceIt() {
        XCTAssertEqual(DesktopListWidth.clamp(400, window: minimum, minimum: minimum), minimum)
    }

    func testAWindowNotMeasuredYetSetsNoUpperBound() {
        XCTAssertEqual(DesktopListWidth.clamp(900, window: 0, minimum: minimum), 900)
    }

    func testWiderWindowButtonsRaiseTheLeast() {
        let room = DesktopListWidth.windowButtonsRoom
        XCTAssertEqual(DesktopListWidth.minimum(windowButtons: 0), minimum)
        XCTAssertEqual(DesktopListWidth.minimum(windowButtons: room), minimum)
        XCTAssertEqual(DesktopListWidth.minimum(windowButtons: room + 20), minimum + 20)
    }

    func testADragFollowsThePointer() {
        var drag = DesktopListWidth.Drag(startWidth: 400)
        XCTAssertEqual(drag.width(at: 30, window: 1200, minimum: minimum), 430)
        XCTAssertEqual(drag.width(at: -50, window: 1200, minimum: minimum), 350)
    }

    func testADragPastALimitTurnsBackAtOnce() {
        var drag = DesktopListWidth.Drag(startWidth: 400)
        // Half of 1000 is the most: the pointer goes 300 past it.
        XCTAssertEqual(drag.width(at: 400, window: 1000, minimum: minimum), 500)
        // Coming back 10 moves the line 10, not only once back at 100.
        XCTAssertEqual(drag.width(at: 390, window: 1000, minimum: minimum), 490)
    }

    func testTheWidthIsKeptAndStandardWithoutOne() throws {
        let suite = "DesktopListWidthTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(DesktopListWidth.remembered(defaults), DesktopListWidth.standard)
        DesktopListWidth.remember(380, in: defaults)
        XCTAssertEqual(DesktopListWidth.remembered(defaults), 380)
    }

    func testANonsenseKeptWidthFallsBackToStandard() throws {
        let suite = "DesktopListWidthTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(-40.0, forKey: DesktopListWidth.defaultsKey)
        XCTAssertEqual(DesktopListWidth.remembered(defaults), DesktopListWidth.standard)
        defaults.set("wide", forKey: DesktopListWidth.defaultsKey)
        XCTAssertEqual(DesktopListWidth.remembered(defaults), DesktopListWidth.standard)
    }

    func testTheStandardWidthFitsAWideWindow() {
        XCTAssertEqual(DesktopListWidth.clamp(DesktopListWidth.standard, window: 1440, minimum: minimum), DesktopListWidth.standard)
    }
}
