import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The narrow window's floating tab bar: the system's own bar gone, the lists' last rows clear of the capsule.
@MainActor
final class MainTabBarTests: XCTestCase {
    func testTheBarHoldsEveryTabInItsOrder() {
        XCTAssertEqual(MainTab.bar, [.chats, .contacts, .calls, .settings])
    }

    func testAListEndsOverTheBarAndTheSystemsBarIsHidden() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let shell = Shell(env: env)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(
            rootView: RouterView { _ in shell.screen(.calls) }
                .environmentObject(env)
                .environmentObject(env.avatars)
        )
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let views = Self.descendants(of: window)
        for bar in views.compactMap({ $0 as? UITabBar }) {
            XCTAssertTrue(bar.isHidden || bar.alpha == 0 || bar.frame.minY >= window.bounds.maxY)
        }
        let list = try XCTUnwrap(views.compactMap { $0 as? UIScrollView }.max { $0.bounds.height < $1.bounds.height })
        // the capsule is a finger's height at the least
        XCTAssertGreaterThanOrEqual(list.adjustedContentInset.bottom, window.safeAreaInsets.bottom + SharedStyle.Size.hitTarget)
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
