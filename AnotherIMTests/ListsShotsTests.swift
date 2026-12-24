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
        // the search open, Cancel beside the field
        model.isSearchOpen = true
        model.searchString = "pa"
        try shoot("chats-search", env: env) {
            ChatsListScreen(viewModel: model, onNewChat: {})
        }
    }

    /// two room invitations with long addresses: one a bookmark names, one nobody named yet
    func testTheInvitations() async throws {
        let now = Date().timeIntervalSince1970 * 1_000_000
        func invite(_ jid: String, _ name: String, minutesAgo: Double) -> JSONValue {
            [
                "jid": .string(jid), "name": .string(name), "groupchat": true, "kind": "muc", "autojoin": false,
                "invited": true, "last_activity": .number(now - minutesAgo * 60_000_000)
            ]
        }
        var rows = UIShotsTests.chatRows().prefix(2).map(\.raw)
        rows.insert(invite("design-review-for-the-new-chat-list@conference.a-rather-long-server-name.example.org?join", "Design review", minutesAgo: 0), at: 0)
        rows.insert(invite("weekly-planning-and-everything-else-that-comes-up@muc.another-long-domain.example.net?join", "", minutesAgo: 1), at: 1)
        let list = JSONValue.array(rows)
        let env = try await environment { frame in
            "\(frame.module) \(frame.method)" == "chatlist get" ? list : nil
        }
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.hasLoaded && model.hasAnyChats } }
        try shoot("invites", env: env) {
            ChatsListScreen(viewModel: model, onNewChat: {})
        }
    }

    /// a request for a secret chat on a wide and a narrow phone, the choice of a device, the strips under the header
    func testTheSecretChats() async throws {
        let now = JSONValue.number(Date().timeIntervalSince1970 * 1_000_000)
        func secret(_ name: String, _ state: String) -> JSONValue {
            let jid = JSONValue.string("\(name.count)@example.org/Phone")
            return [
                "jid": jid, "peer": .string("\(name.count)@example.org"), "name": .string(name),
                "kind": "secret", "otr_state": .string(state), "last_activity": now
            ]
        }
        let list = JSONValue.array([secret("Ann", "pending"), secret("Bartholomew Featherstonehaugh", "pending"), secret("Carol", "encrypted")])
        let env = try await environment { "\($0.module) \($0.method)" == "chatlist get" ? list : nil }
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.hasLoaded && model.hasAnyChats } }
        for width: CGFloat in [402, 375, 320] {
            try shoot("secret-requests-\(Int(width))", env: env, width: width) { ChatsListScreen(viewModel: model, onNewChat: {}) }
        }

        func device(_ client: String) -> TackyPresence {
            TackyPresence(["show": "available", "client": ["name": .string(client), "features": ["urn:xmpp:otr:0"]]])
        }
        let devices = SecretChat.devices(["another.im (iOS)": device("another.im"), "laptop": device("Gajim")], tagged: false)
        try shoot("secret-devices", env: env) { SecretDeviceSheet(name: "Ann", devices: devices) { _ in } }

        let owner = try BareJID(account)
        let entry = ChatEntry(["jid": "ann@example.org/Phone", "peer": "ann@example.org", "kind": "secret", "otr_state": "encrypted", "otr_trust": "untrusted"])
        let session = SecretSession(owner: owner, entry: entry) { nil }
        try shoot("secret-strip-unverified", env: env) {
            VStack(spacing: 0) {
                SecretChatStrip(secret: session, name: "Ann") { _ in }
                Spacer()
            }
        }
    }

    /// the Chats tab tapped again with the search open (over a scrolled list and at its start) and with it closed:
    /// the search closes and the list stands at its start, nothing over its first row
    func testTheChatListRetap() async throws {
        let now = Date().timeIntervalSince1970 * 1_000_000
        var people: [JSONValue] = []
        for index in 0 ..< 24 {
            let stamp = JSONValue.number(now - Double(index) * 60_000_000)
            let jid = JSONValue.string("person\(index)@example.org")
            let content: JSONValue = ["type": "text", "body": .string("Message number \(index)")]
            let last: JSONValue = ["id": .string("m\(index)"), "timestamp": stamp, "jid": jid, "content": content]
            people.append(["jid": jid, "name": .string("Person \(index)"), "last_activity": stamp, "last_message": last])
        }
        let rows = JSONValue.array(people)
        let env = try await environment { frame in
            "\(frame.module) \(frame.method)" == "chatlist get" ? rows : nil
        }
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.hasLoaded && model.hasAnyChats } }
        for (name, isOpen, scrolled) in [("retap-search-open", true, true), ("retap-search-open-top", true, false), ("retap-search-closed", false, true)] {
            let taps = RetapTaps()
            let root = RouterView { _ in RetapHost(taps: taps) { ChatsListScreen(viewModel: model, onNewChat: {}) } }
                .environmentObject(env)
                .environmentObject(env.avatars)
            let host = UIHostingController(rootView: root)
            host.overrideUserInterfaceStyle = UIUserInterfaceStyle.light
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = host
            window.makeKeyAndVisible()
            model.isSearchOpen = isOpen
            try await Task.sleep(for: .seconds(1.5))
            let scroll = try XCTUnwrap(Self.scrollView(in: window))
            if scrolled {
                scroll.setContentOffset(CGPoint(x: 0, y: 600 - scroll.adjustedContentInset.top), animated: false)
            }
            try await Task.sleep(for: .seconds(1))
            taps.count += 1
            try await Task.sleep(for: .seconds(1.5))
            let offset = scroll.contentOffset.y + scroll.adjustedContentInset.top
            print("\(name): offset \(offset), search open \(model.isSearchOpen)")
            XCTAssertEqual(offset, 0, accuracy: 1, name)
            XCTAssertFalse(model.isSearchOpen, name)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
            model.isSearchOpen = false
        }
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for sub in view.subviews {
            if let found = scrollView(in: sub) { return found }
        }
        return nil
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

    func testTheCalls() async throws {
        let now = Date().timeIntervalSince1970 * 1_000_000
        func call(_ jid: String, _ minutesAgo: Double, state: String, out: Bool, video: Bool = false, millis: Double = 0) -> JSONValue {
            [
                "timestamp": .number(now - minutesAgo * 60_000_000), "jid": .string(jid), "id": .string("\(jid)-\(minutesAgo)"),
                "content": ["type": "call", "state": .string(state), "direction": .string(out ? "out" : "in"), "video": .bool(video), "duration_ms": .number(millis)]
            ]
        }
        let history: JSONValue = [
            call("pavel@another.im", 5, state: "ended", out: true, millis: 70_000),
            call("ann@example.org", 60, state: "missed", out: false),
            call("bob@example.org", 60 * 26, state: "ended", out: false, video: true, millis: 754_000),
            call("carol@example.org", 60 * 27, state: "unanswered", out: true)
        ]
        let env = try await environment { frame in
            "\(frame.module) \(frame.method)" == "calls history" ? history : nil
        }
        let model = CallsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.hasLoaded } }
        try shoot("calls", env: env) {
            CallsListScreen(viewModel: model, isActive: true)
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
    private func shoot(_ name: String, env: AppEnvironment, width: CGFloat = 402, @ViewBuilder _ screen: @escaping () -> some View) throws {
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
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 874))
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

/// the tab bar's taps on the selected Chats tab, for a screen drawn without it
private final class RetapTaps: ObservableObject {
    @Published var count = 0
}

private struct RetapHost<Content: View>: View {
    @ObservedObject var taps: RetapTaps
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().environment(\.listTopRequests, taps.count)
    }
}
