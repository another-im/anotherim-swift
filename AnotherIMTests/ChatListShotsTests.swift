import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// Chat list rows from a fake server: every kind of line the list draws.
@MainActor
enum ChatListFixture {
    static let account = "me@example.org"
    static let base: Int64 = 1_780_000_000_000_000
    static let minute: Int64 = 60_000_000

    static func row(
        _ jid: String,
        name: String,
        minutes: Int64,
        unread: Int = 0,
        message: [String: JSONValue],
        extra: [String: JSONValue] = [:]
    ) -> JSONValue {
        let stamp = Double(base - minutes * minute)
        var last = message
        last["timestamp"] = .number(stamp)
        last["jid"] = .string(jid)
        if last["encryption"] == nil { last["encryption"] = "omemo" }
        var fields: [String: JSONValue] = [
            "jid": .string(jid), "name": .string(name), "last_activity": .number(stamp), "unread": .number(Double(unread)),
            "last_message": .object(last)
        ]
        for (key, value) in extra { fields[key] = value }
        return .object(fields)
    }

    static func text(_ body: String, outgoing: Bool = false, status: String = "", extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        var fields: [String: JSONValue] = ["is_outgoing": .bool(outgoing), "content": ["type": "text", "body": .string(body)]]
        if !status.isEmpty { fields["remote_status"] = .string(status) }
        for (key, value) in extra { fields[key] = value }
        return fields
    }

    static func rows() -> [JSONValue] {
        [
            row("ann@example.org", name: "Ann Lee", minutes: 2, unread: 2, message: text("Shall we meet at the station at nine, or is that too early for you? I can bring the tickets")),
            row("book@conference.example.org?join", name: "Book Club", minutes: 5, unread: 14, message: text("I finished it last night, the ending is something else", extra: ["nick": "maya"]),
                extra: ["groupchat": true, "room_state": "joined", "unread_mentions": 1, "pinned": 1]),
            row("jonas@example.org", name: "Jonas Weber", minutes: 30, message: text("See you tomorrow", outgoing: true, status: "read")),
            row("sam@example.org", name: "Sam Rivera", minutes: 70, unread: 3, message: text("ok, muted for now"), extra: ["muted": true, "muted_until": "never"]),
            row("lena@example.org", name: "Lena", minutes: 120, message: [
                "is_outgoing": false,
                "content": ["type": "media", "body": "", "attachments": [["type": "image", "name": "roof.jpg", "mime": "image/jpeg"]]]
            ]),
            row("stranger@example.net", name: "stranger", minutes: 180, message: ["content": ["type": "subscription_request", "body": ""], "encryption": ""]),
            row("plain@example.org", name: "Mark", minutes: 300, message: text("this one went without encryption, so the row shows an open lock before the words", extra: ["encryption": ""])),
            row("dev@conference.example.org?join", name: "Developers", minutes: 600, unread: 40, message: text("the build is green again", extra: ["nick": "kai"]),
                extra: ["groupchat": true, "room_state": "joined", "muted": true]),
            row("pat@example.org", name: "Pat", minutes: 1500, message: text("Sent", outgoing: true, status: "delivered"), extra: ["marked_unread": true])
        ]
    }

    struct Fed {
        let env: AppEnvironment
        let model: ChatsListViewModel
        let transport: FakeTransport
    }

    /// a draft newer than its chat's last message, for the row's "Draft:" line
    static let drafts: JSONValue = [
        "entries": [[
            "key": "draft/jonas@example.org", "value": #"{"text":"I'll call you after the meeting, keep the evening free"}"#,
            "ts": .number(Double(base)), "exists": true
        ]],
        "more": false
    ]

    /// the user's own workspace, Work: people only, in front
    static let workspaces: JSONValue = [
        "windows": #"{"value":{"workspaces":[{"id":"w1","name":"Work","filter":{"symbol":"💼","color":"teal","types":["people"]}}]}}"#,
        "tags_active": "w1"
    ]

    static func model(rows: [JSONValue], settings: JSONValue = [:]) async throws -> Fed {
        let account = account
        let drafts = drafts
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "blocking list": []
            case "chatlist get": .array(rows)
            case "nick get": ""
            case "sync list": drafts
            case "setting get_many": settings
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return Fed(env: env, model: model, transport: transport)
    }

    static func host(_ env: AppEnvironment, style: UIUserInterfaceStyle, size: CGSize, @ViewBuilder _ screen: @escaping () -> some View) -> UIWindow {
        let root = RouterView { _ in screen() }
            .environmentObject(env)
            .environmentObject(env.avatars)
            .modifier(TextScaleBody())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        return window
    }
}

/// The rebuilt chat list drawn into PNGs for the eye: the phone's list, rows with a swipe open and the open chat's
/// fill, the wide window's column; light and dark. Only with CHAT_SHOTS_DIR set (TEST_RUNNER_CHAT_SHOTS_DIR for
/// xcodebuild); CHAT_SHOTS_SUFFIX names a run (a text size set on the simulator).
@MainActor
final class ChatListShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private var suffix = ""

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"], "no CHAT_SHOTS_DIR")
        suffix = ProcessInfo.processInfo.environment["CHAT_SHOTS_SUFFIX"].map { "-" + $0 } ?? ""
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"] == nil ? XCTestSuite(name: "ChatListShotsTests (off)") : super.defaultTestSuite
    }

    func testTheList() async throws {
        let fed = try await ChatListFixture.model(rows: ChatListFixture.rows())
        let env = fed.env
        let model = fed.model
        let count = ChatListFixture.rows().count
        await waitUntil { await MainActor.run { (model.chats.values.first ?? []).count == count } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("list-\(name(style))", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack {
                    ChatsListScreen(viewModel: model, onNewChat: {})
                }
            }
            let held = (model.chats.values.first ?? [])[1].id
            try shoot("menu-\(name(style))", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack {
                    ChatsListScreen(viewModel: model, onNewChat: {}, initialMenuRowID: held)
                }
            }
            try shoot("wide-\(name(style))", env: env, style: style, size: CGSize(width: 320, height: 700)) {
                NavigationStack {
                    ChatsListScreen(viewModel: model, onNewChat: {})
                }
                .environment(\.isWideWindow, true)
            }
        }
        model.searchString = "an"
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("search-\(name(style))", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack {
                    ChatsListScreen(viewModel: model, onNewChat: {})
                }
            }
        }
        model.stop()
    }

    func testTheWorkspaces() async throws {
        let fed = try await ChatListFixture.model(rows: ChatListFixture.rows(), settings: ChatListFixture.workspaces)
        let env = fed.env
        let model = fed.model
        await waitUntil { await MainActor.run { model.activeWorkspaceID == "w1" && !(model.chats.values.first ?? []).isEmpty } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("workspace-\(name(style))", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack {
                    ChatsListScreen(viewModel: model, onNewChat: {})
                }
            }
            let calls = CallsListViewModel(appEnv: env)
            try shoot("workspace-wide-\(name(style))", env: env, style: style, size: CGSize(width: 400, height: 700)) {
                HStack(spacing: 0) {
                    MainRail(selectedTab: .constant(.chats), chats: model, calls: calls)
                        .frame(width: SharedStyle.Rail.width)
                    NavigationStack {
                        ChatsListScreen(viewModel: model, onNewChat: {})
                    }
                }
                .environment(\.isWideWindow, true)
            }
            try shoot("rail-badges-\(name(style))", env: env, style: style, size: CGSize(width: 320, height: 120)) {
                HStack(spacing: SharedStyle.Space.x24) {
                    ForEach([1, 27, 1000], id: \.self) { count in
                        ChatWorkspaceSquare(workspace: model.workspaces.first { !$0.isEverything } ?? .everything)
                            .railBadge(count)
                    }
                    Image(systemName: MainTab.chats.icon)
                        .font(SharedStyle.Fonts.title3)
                        .railBadge(27)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SharedStyle.Colors.Background.light)
            }
            let editor = model.workspaceEditor(for: model.workspaces.first { $0.id == "w1" })
            try shoot("workspace-editor-\(name(style))", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                ChatWorkspaceEditor(model: editor, onSaved: { _ in })
            }
        }
        model.stop()
    }

    func testTheStorageUpgrade() async throws {
        let fed = try await ChatListFixture.model(rows: ChatListFixture.rows())
        let model = fed.model
        let count = ChatListFixture.rows().count
        await waitUntil { await MainActor.run { (model.chats.values.first ?? []).count == count } }
        let args: [String: JSONValue] = ["acc": .string(ChatListFixture.account), "done": 3, "total": 8, "step": "index"]
        fed.env.storageNotices.handle(XMPPEvent(TackyEvent(module: "storage", name: "Upgrading", args: .object(args))))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("upgrade-\(name(style))", env: fed.env, style: style, size: CGSize(width: 393, height: 600)) {
                NavigationStack {
                    ChatsListScreen(viewModel: model, onNewChat: {})
                }
            }
        }
        model.stop()
    }

    func testTheRows() async throws {
        let fed = try await ChatListFixture.model(rows: ChatListFixture.rows())
        let env = fed.env
        let model = fed.model
        let count = ChatListFixture.rows().count
        await waitUntil { await MainActor.run { (model.chats.values.first ?? []).count == count } }
        let items = Array((model.chats.values.first ?? []).prefix(3))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("rows-\(name(style))", env: env, style: style, size: CGSize(width: 393, height: 420)) {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        ChatListRow(
                            avatars: env.avatars,
                            model: ChatListRowModel(item: item, isOpen: index == 2),
                            swipeEdge: index == 0 ? .trailing : index == 1 ? .leading : nil,
                            onAction: { _ in }
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .background(SharedStyle.Colors.Background.light)
            }
        }
        model.stop()
    }

    private func name(_ style: UIUserInterfaceStyle) -> String {
        style == .dark ? "dark" : "light"
    }

    private func shoot(_ name: String, env: AppEnvironment, style: UIUserInterfaceStyle, size: CGSize, @ViewBuilder _ screen: @escaping () -> some View) throws {
        let window = ChatListFixture.host(env, style: style, size: size, screen)
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name)\(suffix).png"))
    }
}
