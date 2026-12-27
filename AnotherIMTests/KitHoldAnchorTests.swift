import UIKit
import XCTest
@testable import AnotherIM

/// The hold of a bubble or a row runs on the window, outside SwiftUI's gestures, so a button or the selectable text
/// in the view cannot take it; a hold inside another opens first.
@MainActor
final class KitHoldAnchorTests: XCTestCase {
    func testTheHoldIsTheWindowsWhileItsViewIsThere() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let anchor = KitHoldAnchorView(frame: CGRect(x: 10, y: 10, width: 200, height: 100))
        XCTAssertNil(anchor.hold.view)
        window.addSubview(anchor)
        XCTAssertTrue(anchor.hold.view === window)
        XCTAssertEqual(anchor.hold.minimumPressDuration, SharedStyle.Motion.hold)
        anchor.removeFromSuperview()
        XCTAssertNil(anchor.hold.view)
        XCTAssertFalse(window.gestureRecognizers?.contains(anchor.hold) ?? false)
    }

    func testTheViewGivesBeforeTheMenuByAFixedInsetNeverUnderSevenTenths() {
        XCTAssertEqual(SharedStyle.Motion.hold, 0.32, accuracy: 0.001, "0.12 s still, 0.2 s giving")
        XCTAssertEqual(KitHoldPress.scale(width: 300), 0.95, accuracy: 0.001)
        XCTAssertEqual(KitHoldPress.scale(width: 44), 0.7, "a small button")
        XCTAssertEqual(KitHoldPress.scale(width: 0), 1, "a view not laid out yet")
    }

    func testAHoldInsideAnotherOpensFirst() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let bubble = KitHoldAnchorView(frame: CGRect(x: 10, y: 10, width: 300, height: 200))
        let chip = KitHoldAnchorView(frame: CGRect(x: 200, y: 170, width: 42, height: 22))
        let beside = KitHoldAnchorView(frame: CGRect(x: 10, y: 300, width: 300, height: 200))
        [bubble, chip, beside].forEach(window.addSubview)
        XCTAssertTrue(bubble.hold.gestureRecognizer(bubble.hold, shouldRequireFailureOf: chip.hold), "the bubble waits for its chip")
        XCTAssertFalse(chip.hold.gestureRecognizer(chip.hold, shouldRequireFailureOf: bubble.hold))
        XCTAssertFalse(bubble.hold.gestureRecognizer(bubble.hold, shouldRequireFailureOf: beside.hold))
        XCTAssertFalse(bubble.hold.gestureRecognizer(bubble.hold, shouldRequireFailureOf: UILongPressGestureRecognizer()))
    }

    func testTheCellsTapsWaitForTheHoldButNotItsSwipeOrScroll() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let cell = UICollectionViewCell(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let text = UIView(frame: CGRect(x: 10, y: 10, width: 300, height: 200))
        let anchor = KitHoldAnchorView(frame: text.frame)
        [text, anchor].forEach(cell.contentView.addSubview)
        window.addSubview(cell)
        let other = UIView(frame: CGRect(x: 0, y: 400, width: 400, height: 300))
        window.addSubview(other)
        func added<T: UIGestureRecognizer>(_ recognizer: T, to view: UIView) -> T {
            view.addGestureRecognizer(recognizer)
            return recognizer
        }
        let hold = anchor.hold
        XCTAssertTrue(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UITapGestureRecognizer(), to: text)), "a button's tap")
        XCTAssertTrue(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UILongPressGestureRecognizer(), to: text)), "the text's selection")
        XCTAssertFalse(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UIPanGestureRecognizer(), to: text)), "the swipe to reply")
        XCTAssertFalse(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UITapGestureRecognizer(), to: other)), "another row")
        let screen = UIView(frame: window.bounds)
        window.addSubview(screen)
        screen.addSubview(cell)
        XCTAssertTrue(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UITapGestureRecognizer(), to: screen)), "the screen's tap, which puts the keyboard away")
        XCTAssertFalse(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UILongPressGestureRecognizer(), to: screen)), "the screen's other gestures")
        XCTAssertFalse(hold.gestureRecognizer(hold, shouldBeRequiredToFailBy: added(UITapGestureRecognizer(), to: window)), "the window's")
    }
}
