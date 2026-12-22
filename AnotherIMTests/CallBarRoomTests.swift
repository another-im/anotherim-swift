import UIKit
import XCTest
@testable import AnotherIM

/// The room a folded call's bar takes from the app: the app's window moved down by the bar's part below the status
/// area on a phone and an iPad, a top inset on the Mac; and what UIKit does with a window so moved, on this simulator, which the rule rests on.
@MainActor
final class CallBarRoomTests: XCTestCase {
    private let scene = CGRect(x: 0, y: 0, width: 440, height: 956)
    /// from the top of the scene, under the status area, to its words' foot
    private let bar = CGRect(x: 0, y: 0, width: 440, height: 88)

    func testThePhonesWindowMovesDownByTheBarBelowTheStatusAreaItsBottomWhereItWas() {
        let moved = CallBarRoom.appWindow(scene: scene, bar: bar, statusArea: 62, movesWindow: true)
        XCTAssertEqual(moved, CGRect(x: 0, y: 26, width: 440, height: 930))
        XCTAssertEqual(moved.maxY, scene.maxY)
        XCTAssertEqual(CallBarRoom.appInset(bar: bar, movesWindow: true), 0, "no room twice")
    }

    func testWithoutTheBarTheWindowIsTheScenes() {
        XCTAssertEqual(CallBarRoom.appWindow(scene: scene, bar: nil, statusArea: 62, movesWindow: true), scene)
        XCTAssertEqual(CallBarRoom.appWindow(scene: scene, bar: .zero, statusArea: 62, movesWindow: true), scene)
        XCTAssertEqual(CallBarRoom.appInset(bar: nil, movesWindow: false), 0)
    }

    func testOnTheMacTheWindowStaysAndTheBarIsAnInset() {
        let underTitleBar = CGRect(x: 0, y: 28, width: 440, height: 44)
        XCTAssertEqual(CallBarRoom.appWindow(scene: scene, bar: underTitleBar, statusArea: 28, movesWindow: false), scene)
        XCTAssertEqual(CallBarRoom.appInset(bar: underTitleBar, movesWindow: false), 44)
    }

    func testASmallStatusBarOrAnIPadsSceneKeepsTheRule() {
        let small = CGRect(x: 0, y: 0, width: 375, height: 667)
        XCTAssertEqual(CallBarRoom.appWindow(scene: small, bar: CGRect(x: 0, y: 0, width: 375, height: 46), statusArea: 20, movesWindow: true), CGRect(x: 0, y: 26, width: 375, height: 641))
        let tile = CGRect(x: 0, y: 0, width: 507, height: 1112)
        XCTAssertEqual(CallBarRoom.appWindow(scene: tile, bar: CGRect(x: 0, y: 0, width: 507, height: 50), statusArea: 24, movesWindow: true), CGRect(x: 0, y: 26, width: 507, height: 1086))
        XCTAssertEqual(CallBarRoom.appWindow(scene: tile, bar: CGRect(x: 0, y: 0, width: 507, height: 44), statusArea: 0, movesWindow: true).minY, 44, "no status area: the whole touch")
        XCTAssertEqual(CallBarRoom.appWindow(scene: scene, bar: CGRect(x: 0, y: 0, width: 440, height: 2000), statusArea: 62, movesWindow: true).height, 0, "never below the scene")
        XCTAssertEqual(CallBarRoom.appWindow(scene: scene, bar: CGRect(x: 0, y: 0, width: 440, height: 40), statusArea: 62, movesWindow: true), scene, "never above it")
    }

    // MARK: - UIKit with a moved window

    func testTheContentOfAWindowMovedByTheBarStartsUnderIt() throws {
        let (moved, bar) = try windows()
        let root = try XCTUnwrap(moved.rootViewController)
        XCTAssertEqual(moved.frame.minY + root.view.safeAreaInsets.top, bar.maxY, "the status area's inset, wherever the window stands")
        XCTAssertEqual(root.view.safeAreaInsets.bottom, moved.safeAreaInsets.bottom, "the bottom where it was")
    }

    func testASheetAndACoverOfAWindowMovedByTheBarAreUnderIt() throws {
        let (moved, bar) = try windows()
        for style in [UIModalPresentationStyle.pageSheet, .fullScreen] {
            let shown = UIViewController()
            shown.modalPresentationStyle = style
            moved.rootViewController?.present(shown, animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let inWindow = shown.view.convert(shown.view.bounds, to: nil)
            XCTAssertEqual(shown.view.window, moved)
            XCTAssertGreaterThanOrEqual(moved.frame.minY + inWindow.minY + shown.view.safeAreaInsets.top, bar.maxY, "\(style.rawValue) content under the bar")
            XCTAssertEqual(moved.frame.minY + inWindow.maxY, moved.frame.maxY, accuracy: 0.5, "\(style.rawValue) down to the bottom")
            moved.rootViewController?.dismiss(animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
    }

    /// a window moved by the rule under a bar reaching 26 pt below the safe area's top of one over this simulator's
    /// whole scene
    private func windows() throws -> (UIWindow, CGRect) {
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let full = UIWindow(windowScene: windowScene)
        full.rootViewController = UIViewController()
        full.isHidden = false
        let moved = UIWindow(windowScene: windowScene)
        moved.rootViewController = UIViewController()
        moved.makeKeyAndVisible()
        addTeardownBlock {
            full.isHidden = true
            moved.isHidden = true
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let top = try XCTUnwrap(full.rootViewController).view.safeAreaInsets.top
        let bar = CGRect(x: 0, y: 0, width: full.bounds.width, height: top + 26)
        moved.frame = CallBarRoom.appWindow(scene: full.frame, bar: bar, statusArea: top, movesWindow: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (moved, bar)
    }
}
