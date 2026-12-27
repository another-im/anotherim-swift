import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// "Synchronizing…" and "Refresh failed" stand in the search field: the list under it never moves for them.
@MainActor
final class ChatsListStatusTests: XCTestCase {
    private let account = "me@example.org"

    func testTheStatusStandsInTheFieldAndTheListStays() async throws {
        let account = account
        for isWide in [false, true] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let transport = FakeTransport()
                transport.answerRequests { frame in
                    switch "\(frame.module) \(frame.method)" {
                    case "account list": [.string(account)]
                    case "account get": ["jid": .string(account), "enabled": true]
                    case "blocking list": []
                    case "chatlist get": [["jid": "ann@example.org", "name": "Ann", "last_activity": 1_700_000_000_000_000]]
                    default: .null
                    }
                }
                let env = AppEnvironment.makeForTesting(transport: transport)
                try await env.xmppRuntime().start()
                let model = ChatsListViewModel(appEnv: env)
                await model.activate()
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
                window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                window.rootViewController = UIHostingController(
                    rootView: RouterView { _ in ChatsListScreen(viewModel: model, onNewChat: {}).environment(\.isWideWindow, isWide) }
                        .environmentObject(env)
                        .environmentObject(env.avatars)
                        .environment(\.dynamicTypeSize, size)
                )
                window.makeKeyAndVisible()
                defer { window.isHidden = true }

                let name = "wide \(isWide), \(size)"
                try await shows("Search", in: window, name)
                let top = try listTop(window)
                transport.emit("message", "CatchupStarted", ["acc": .string(account), "jid": ""])
                try await shows("Synchronizing…", in: window, name)
                XCTAssertEqual(try listTop(window), top, name)
                model.isSearchOpen = true
                try await shows("Search", in: window, name)
                model.isSearchOpen = false
                try await shows("Synchronizing…", in: window, name)
                transport.emit("message", "CatchupDone", ["acc": .string(account), "jid": ""])
                try await shows("Search", in: window, name)
                XCTAssertEqual(try listTop(window), top, name)

                transport.answerRequests { _ in nil }
                let asked = transport.calls("chatlist", "get").count
                transport.emit("chatlist", "Changed", ["acc": .string(account)])
                await waitUntil { transport.calls("chatlist", "get").count > asked }
                transport.fail(try XCTUnwrap(transport.last("chatlist", "get")?.token), "store locked")
                try await shows("Refresh failed", in: window, name)
                XCTAssertEqual(try listTop(window), top, name)
            }
        }
    }

    private func shows(_ prompt: String, in window: UIWindow, _ name: String, line: UInt = #line) async throws {
        var shown: String?
        for _ in 0 ..< 60 {
            shown = Self.descendants(of: window).compactMap { ($0 as? UITextField)?.placeholder }.first
            if shown == prompt { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(shown, prompt, name, line: line)
        // a line that slid in would still be on its way
        try await Task.sleep(for: .milliseconds(500))
    }

    private func listTop(_ window: UIWindow) throws -> CGFloat {
        let scrolls = Self.descendants(of: window).compactMap { $0 as? UIScrollView }
        return try XCTUnwrap(scrolls.max { $0.bounds.height < $1.bounds.height }).adjustedContentInset.top
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
