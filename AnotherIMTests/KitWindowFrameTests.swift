@testable import AnotherIM
import SwiftUI
import XCTest

/// a menu's anchor: where its view stands in the window, a list's row too, read when the menu opens
@MainActor
final class KitWindowFrameTests: XCTestCase {
    func testARowsPlaceInTheWindowFollowsTheListsScroll() throws {
        let place = KitWindowFrame()
        let list = List {
            ForEach(0 ..< 40, id: \.self) { index in
                if index == 12 {
                    Text("row \(index)").background(KitWindowFrameProbe(frame: place))
                } else {
                    Text("row \(index)")
                }
            }
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: list)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(1))

        let before = place.rect
        XCTAssertFalse(before.isEmpty)
        XCTAssertGreaterThan(before.minY, 200, "the row's place in the window, not in its own cell: \(before)")

        let scroll = try XCTUnwrap(Self.descendants(of: window).compactMap { $0 as? UIScrollView }.first)
        scroll.contentOffset.y += 100
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(place.rect.minY, before.minY - 100, accuracy: 1)
    }

    func testTheProbeKeepsTheEnvironmentItStandsIn() {
        let place = KitWindowFrame()
        let view = Text("menu")
            .background(KitWindowFrameProbe(frame: place))
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.colorScheme, .dark)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(place.environment.layoutDirection, .rightToLeft)
        XCTAssertEqual(place.environment.colorScheme, .dark)
        XCTAssertTrue(place.window === window)
    }

    func testAViewOffTheWindowHasNoPlace() {
        XCTAssertEqual(KitWindowFrame().rect, .zero)
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
