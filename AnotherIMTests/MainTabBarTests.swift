import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The narrow window's floating tab bar: the system's own bar gone, the lists' last rows clear of the capsule.
@MainActor
final class MainTabBarTests: XCTestCase {
    func testTheBarHoldsEveryTabInItsOrder() {
        XCTAssertEqual(MainTab.bar, [.calls, .contacts, .chats, .settings])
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

    /// a row runs on under the bar: held there, only the Chats tab answers
    func testAHoldOnTheBarNeverReachesTheRowUnderIt() async throws {
        let account = "me@example.org"
        let now = Date().timeIntervalSince1970 * 1_000_000
        let rows = JSONValue.array((0 ..< 20).map { index in
            ["jid": .string("person\(index)@example.org"), "name": .string("Person \(index)"), "last_activity": .number(now - Double(index) * 60_000_000)]
        })
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "chatlist get": rows
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "blocking list": []
            case "nick get": ""
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let shell = Shell(env: env)
        await shell.activate()
        await waitUntil { await MainActor.run { shell.chats.hasAnyChats } }
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(
            rootView: RouterView { _ in shell.screen(.chats) }
                .environmentObject(env)
                .environmentObject(env.avatars)
        )
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1.5))
        let holds = (window.gestureRecognizers ?? []).compactMap { $0 as? KitHoldRecognizer }
        let place = { (hold: KitHoldRecognizer) in hold.anchor.map { $0.convert($0.bounds, to: nil) } ?? .zero }
        let rowHolds = holds.filter { place($0).width > window.bounds.width * 0.9 }
        let chats = try XCTUnwrap(holds.filter { !rowHolds.contains($0) }.max { place($0).minY < place($1).minY })
        let answering = { (point: CGPoint) in
            let touch = HeldTouch(at: point, on: window.hitTest(point, with: nil))
            return holds.filter { $0.gestureRecognizer($0, shouldReceive: touch) }
        }
        let tab = place(chats)
        XCTAssertTrue(rowHolds.contains { place($0).contains(CGPoint(x: tab.midX, y: tab.midY)) }, "a row under the tab")
        XCTAssertEqual(answering(CGPoint(x: tab.midX, y: tab.midY)), [chats])
        let first = tab.minX - tab.width * CGFloat(try XCTUnwrap(MainTab.bar.firstIndex(of: .chats)))
        XCTAssertGreaterThan(first, 0)
        for x in stride(from: first + 4, to: window.bounds.width - first, by: 10) where !(tab.minX - 4 ... tab.maxX + 4).contains(x) {
            XCTAssertEqual(answering(CGPoint(x: x, y: tab.midY)), [], "\(x)")
        }
        let row = try XCTUnwrap(rowHolds.first { place($0).maxY < tab.minY && place($0).minY > 200 })
        let on = CGPoint(x: place(row).midX, y: place(row).midY)
        XCTAssertEqual(answering(on), [row], "a row clear of the bar")
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}

/// a finger down at a point of the window, on the view the window found there
private final class HeldTouch: UITouch {
    private let point: CGPoint
    private let found: UIView?

    init(at point: CGPoint, on found: UIView?) {
        self.point = point
        self.found = found
        super.init()
    }

    override var view: UIView? {
        found
    }

    override func location(in view: UIView?) -> CGPoint {
        view?.convert(point, from: nil) ?? point
    }
}
