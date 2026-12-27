import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The own menus where the room is short, drawn into PNGs for the eye: a chat row's at the list's foot behind the
/// floating bar; light, dark and at the largest text. Only with MENU_SHOTS_DIR set (TEST_RUNNER_MENU_SHOTS_DIR for
/// xcodebuild).
@MainActor
final class MenuShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private let account = "me@example.org"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["MENU_SHOTS_DIR"], "no MENU_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["MENU_SHOTS_DIR"] == nil ? XCTestSuite(name: "MenuShotsTests (off)") : super.defaultTestSuite
    }

    func testTheRowMenu() async throws {
        let env = try await environment()
        let shell = Shell(env: env)
        await shell.activate()
        await waitUntil { await MainActor.run { shell.chats.hasLoaded && shell.chats.hasAnyChats } }
        for (suffix, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
            let root = RouterView { _ in shell.screen(.chats) }
                .environmentObject(env)
                .environmentObject(env.avatars)
                .environment(\.dynamicTypeSize, size)
            for name in ["top", "above", "behind", "foot"] {
                let window = try show(AnyView(root), style: style)
                try await Task.sleep(for: .seconds(1.5))
                let rows = Self.anchors(in: window)
                let bar = window.bounds.maxY - window.safeAreaInsets.bottom - 40
                let pick = switch name {
                case "top": rows.first { $0.1.minY > 120 }
                case "above": rows.last { $0.1.maxY <= bar }
                case "behind": rows.first { $0.1.maxY > bar }
                default: rows.last { $0.1.minY < window.bounds.maxY - 20 }
                }
                let (anchor, frame) = try XCTUnwrap(pick)
                anchor.hold.onHold()
                try await Task.sleep(for: .seconds(1))
                print("row-\(name)-\(suffix): row \(frame), windows \(Self.windows.count)")
                try draw("row-\(name)-\(suffix)")
                Self.windows.filter { $0.windowLevel >= window.windowLevel }.forEach { $0.isHidden = true }
            }
        }
    }

    // MARK: - Drawing

    private func show(_ root: AnyView, style: UIUserInterfaceStyle) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        return window
    }

    /// every shown window, the lowest first: a menu stands in one of its own
    private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .filter { !$0.isHidden }.sorted { $0.windowLevel < $1.windowLevel }
    }

    private func draw(_ name: String) throws {
        let windows = Self.windows
        let bounds = try XCTUnwrap(windows.first).bounds
        let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            windows.forEach { $0.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }

    /// the held views in the window, from the top
    private static func anchors(in window: UIWindow) -> [(KitHoldAnchorView, CGRect)] {
        func all(_ view: UIView) -> [KitHoldAnchorView] {
            view.subviews.flatMap { ($0 as? KitHoldAnchorView).map { [$0] } ?? all($0) }
        }
        return all(window).map { ($0, $0.convert($0.bounds, to: nil)) }.sorted { $0.1.minY < $1.1.minY }
    }

    private func environment() async throws -> AppEnvironment {
        let account = account
        let now = Date().timeIntervalSince1970 * 1_000_000
        let extra = (0 ..< 14).map { index -> JSONValue in
            let jid = JSONValue.string("person\(index)@example.org")
            return ["jid": jid, "name": .string("Person \(index)"), "last_activity": .number(now - Double(index + 1) * 60_000_000)]
        }
        let rows = JSONValue.array(UIShotsTests.chatRows().map(\.raw) + extra)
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
        return env
    }
}
