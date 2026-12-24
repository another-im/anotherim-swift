import SwiftUI
import XCTest
@testable import AnotherIM

/// A mouse's wheel over the folder bar moves it sideways, no further than its ends.
@MainActor
final class WheelScrollsSidewaysTests: XCTestCase {
    func testTheWheelsDownMovesTheRowToItsRightAndStopsAtTheEnds() {
        XCTAssertEqual(WheelScrollsSideways.offset(100, wheel: -30, max: 200), 130)
        XCTAssertEqual(WheelScrollsSideways.offset(100, wheel: 30, max: 200), 70)
        XCTAssertEqual(WheelScrollsSideways.offset(190, wheel: -30, max: 200), 200)
        XCTAssertEqual(WheelScrollsSideways.offset(10, wheel: 30, max: 200), 0)
    }

    /// the picked folder is still brought into view with the wheel's position on the row
    func testAPickedTabIsStillBroughtIntoView() throws {
        let picked = Picked()
        let window = show(PickedTabs(picked: picked))
        defer { window.isHidden = true }
        let row = try XCTUnwrap(Self.descendants(of: window).compactMap { $0 as? UIScrollView }.first)
        XCTAssertEqual(row.contentOffset.x, 0, accuracy: 0.5)
        picked.id = 11
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(row.contentOffset.x, row.contentSize.width - row.bounds.width, accuracy: 1)
    }

    private func show(_ view: some View) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return window
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    @Observable final class Picked {
        var id = 0
    }

    private struct PickedTabs: View {
        @Bindable var picked: Picked

        var body: some View {
            KitTabs(tabs: (0 ..< 12).map { KitTabs.Tab(id: $0, title: "Folder \($0)") }, selection: $picked.id)
        }
    }
}
