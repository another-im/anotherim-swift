import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The shell's lists drawn into PNGs from fake data, for the eye: the chat list (with a row's menu), light and
/// dark and at the largest text. Only with LISTS_SHOTS_DIR set (TEST_RUNNER_LISTS_SHOTS_DIR for xcodebuild).
@MainActor
final class ListsShotsTests: XCTestCase {
    private var dir: URL!
    private let account = "me@example.org"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LISTS_SHOTS_DIR"], "no LISTS_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["LISTS_SHOTS_DIR"] == nil ? XCTestSuite(name: "ListsShotsTests (off)") : super.defaultTestSuite
    }

    func testTheChatList() async throws {
        let rows = JSONValue.array(UIShotsTests.chatRows().map(\.raw))
        let env = try await environment { frame in
            "\(frame.module) \(frame.method)" == "chatlist get" ? rows : nil
        }
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.hasLoaded && model.hasAnyChats } }
        try shoot("chats", env: env) {
            ChatsListScreen(viewModel: model, onNewChat: {})
        }
    }

    func testTheContacts() async throws {
        let roster: JSONValue = [
            ["jid": "pavel@another.im", "name": "Pavel", "subscription": "both", "groups": ["Work"]],
            ["jid": "ann@example.org", "name": "Ann", "subscription": "both", "groups": ["Work"]],
            ["jid": "bob@example.org", "name": "Bob", "subscription": "none", "ask": "subscribe", "groups": []],
            ["jid": "carol@example.org", "name": "Carol", "subscription": "both", "groups": []]
        ]
        let env = try await environment { frame in
            "\(frame.module) \(frame.method)" == "roster get" ? roster : nil
        }
        let model = ContactsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.hasLoaded } }
        try shoot("contacts", env: env) {
            ContactsListScreen(viewModel: model)
        }
        let owner = try BareJID(account)
        let peer = try BareJID("pavel@another.im")
        try shoot("contact-card", env: env) {
            NavigationStack {
                ContactInfoScreen(viewModel: ContactInfoViewModel(appEnv: env, owner: owner, peerJID: peer))
            }
        }
    }

    // MARK: - Drawing

    /// an environment whose backend answers `answer`'s frames, the account's own first
    private func environment(_ answer: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> AppEnvironment {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            if let value = answer(frame) { return value }
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "blocking list": return []
            case "nick get": return ""
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }

    /// light, dark, and light at the largest text
    private func shoot(_ name: String, env: AppEnvironment, @ViewBuilder _ screen: @escaping () -> some View) throws {
        for (suffix, style, size) in [
            ("light", UIUserInterfaceStyle.light, DynamicTypeSize.large),
            ("dark", .dark, .large),
            ("largest", .light, .accessibility5)
        ] {
            let root = RouterView { _ in screen() }
                .environmentObject(env)
                .environmentObject(env.avatars)
                .environment(\.dynamicTypeSize, size)
            let host = UIHostingController(rootView: root)
            host.overrideUserInterfaceStyle = style
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = host
            window.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name)-\(suffix).png"))
        }
    }
}
