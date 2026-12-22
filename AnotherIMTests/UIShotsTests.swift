import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The app's main surfaces drawn into PNGs, for the eye: the chat list's rows, the settings' categories,
/// Appearance with its accents, Privacy with an account's privacy pages, and the chat in two accents, light and
/// dark. Only with UI_SHOTS_DIR set (TEST_RUNNER_UI_SHOTS_DIR for xcodebuild).
@MainActor
final class UIShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["UI_SHOTS_DIR"], "no UI_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["UI_SHOTS_DIR"] == nil ? XCTestSuite(name: "UIShotsTests (off)") : super.defaultTestSuite
    }

    func testTheChatList() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let items = Self.chatRows().map { ChatListItem(owner: owner, entry: $0) }
        for (name, style) in [("chatlist-light", UIUserInterfaceStyle.light), ("chatlist-dark", .dark)] {
            let list = ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        ChatListRow(avatars: env.avatars, model: ChatListRowModel(item: item, today: ChatsListScreen.startOfToday), onAction: { _ in })
                    }
                }
            }
            .background(SharedStyle.Colors.Background.light)
            .environmentObject(env)
            try shoot(name, list, style: style, height: 900)
        }
    }

    func testTheSettings() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let settings = NavigationStack {
            SettingsScreen(viewModel: SettingsViewModel(appEnv: env), presentation: .tab)
        }
        .environmentObject(env)
        .environmentObject(env.avatars)
        try shoot("settings-light", settings, style: .light, height: 900)
        try shoot("settings-dark", settings, style: .dark, height: 900)

        for accent in [AppAccent.blue, .pink] {
            let appearance = NavigationStack { InterfaceSettingsScreen() }
                .environmentObject(env)
                .environment(\.appAccent, accent)
            try shoot("appearance-\(accent.rawValue)", appearance, style: .light, height: 900)
        }
    }

    /// Privacy with its Account privacy and Blocked contacts, the accounts list they open, an account's page with its
    /// Privacy row, and that Privacy synced (me@, a choice not synced yet) and not (work@), two other devices keeping
    /// their own on both
    func testTheAccountPrivacyAndThePrivacyPage() async throws {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "account list": ["me@example.org", "work@another.im"]
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "omemo device_id": 1
            case "setting get": .string(frame.args["key"] == "privacy_unsynced" && frame.args["acc"] == "me@example.org" ? "1" : "")

            case "setting privacy_status":
                [
                    "joined": true, "local": .bool(frame.args["acc"] == "work@another.im"), "sources": [:],
                    "devices": [["dev": 1, "local": false], ["dev": 2, "local": true], ["dev": 3, "local": true]],
                    "values": [
                        "send_chat_markers": true, "room_markers_public": false, "send_chat_states": true, "send_idle": false,
                        "messages_from_strangers": false, "calls_from_strangers": false, "contacts_first": true
                    ]
                ]

            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        _ = try await env.reloadAccounts()
        await env.reloadPrivacySwitches()
        await env.reloadPrivacyChoices(of: env.accounts.map(\.bareJID))
        let account = try XCTUnwrap(env.accounts.first)
        let work = try BareJID("work@another.im")
        func page(_ content: @escaping () -> some View) -> some View {
            RouterView { _ in content() }
                .environmentObject(env)
                .environmentObject(env.avatars)
        }
        // also at the pane's width beside the rail and the list in the Mac's first window
        let pane = MainScreen.firstMacWindowSize.width - MainScreen.railWidth - MainScreen.listWidth - 2
        func both(_ name: String, _ view: some View, height: CGFloat) throws {
            try shoot("\(name)-light", view, style: .light, height: height)
            try shoot("\(name)-dark", view, style: .dark, height: height)
            try shoot("\(name)-wide-light", view, style: .light, height: height, width: pane)
        }
        try both("privacy", page { PrivacySettingsScreen(appEnv: env) }, height: 1200)
        // loaded before drawing: an async test holds the main queue, so the list's own .task runs only after the shot
        let accounts = SettingsViewModel(appEnv: env)
        await accounts.activate()
        XCTAssertEqual(accounts.accounts.count, 2)
        try both("privacy-accounts", page { PrivacyAccountsScreen(viewModel: accounts, destination: .privacy) }, height: 500)
        try both("account", page { AccountSettingsScreen(viewModel: AccountSettingsViewModel(appEnv: env, account: account)) }, height: 1900)
        try both("account-privacy-synced", page { AccountPrivacyScreen(account: account.bareJID) }, height: 1000)
        try both("account-privacy-own", page { AccountPrivacyScreen(account: work) }, height: 1000)
    }

    func testTheChat() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let peer = try BareJID("pavel@another.im")
        let items = ChatScreenLayout.buildItems(StylingShotsTests.messages(), isGroupChat: false, highlightedTimestamp: nil)
        for accent in [AppAccent.blue, .green] {
            for (suffix, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
                let list = ScrollEngineListView(items: items, cellContent: { (item: ChatScreenItem) -> AnyView in
                    guard case .message(let container) = item else { return AnyView(Color.clear.frame(height: 20)) }
                    return AnyView(ChatMessageRow(
                        avatars: env.avatars, owner: owner, chat: peer, container: container,
                        canRetry: false, canReply: true, canReact: false, canEdit: false, canRetract: false, canForward: false,
                        allowsPlaintextFallback: false, replyAuthor: "Pavel", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                        onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
                    ))
                })
                .gradientBackground()
                .environment(\.appAccent, accent)
                try shoot("chat-\(accent.rawValue)-\(suffix)", list, style: style, height: 1300)
            }
        }
    }

    private func shoot(_ name: String, _ view: some View, style: UIUserInterfaceStyle, height: CGFloat, width: CGFloat = 402) throws {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }

    private static func message(_ body: String, outgoing: Bool = false, encrypted: Bool = true, extra: [String: JSONValue] = [:]) -> JSONValue {
        var fields: [String: JSONValue] = [
            "timestamp": .number(Date().timeIntervalSince1970 * 1_000_000), "body": .string(body),
            "content": ["type": "text", "body": .string(body)], "is_outgoing": .bool(outgoing),
            "encryption": .string(encrypted ? "omemo" : "")
        ]
        fields.merge(extra) { _, new in new }
        return .object(fields)
    }

    static func chatRows() -> [ChatEntry] {
        let now = Date().timeIntervalSince1970 * 1_000_000
        func row(_ jid: String, _ name: String, _ last: JSONValue, _ more: [String: JSONValue] = [:]) -> ChatEntry {
            var fields: [String: JSONValue] = ["jid": .string(jid), "name": .string(name), "last_activity": .number(now), "last_message": last]
            fields.merge(more) { _, new in new }
            return ChatEntry(.object(fields))
        }
        return [
            row("pavel@another.im", "Pavel", message("The build is green, the swipe between the tabs works and the rows keep one height now"),
                ["unread": 3, "pinned": 1]),
            // a room's default, mentions only: the count pale, the "@" not
            row("team@conference.another.im?join", "another.im team", message("tomorrow at ten", extra: ["nick": "Ann"]),
                ["groupchat": true, "kind": "muc", "unread": 12, "unread_mentions": 1, "muted": true, "notify": "mentions"]),
            row("ann@example.org", "Ann", message("A message that went in the clear and is long enough to wrap onto the second line under the lock", encrypted: false)),
            row("bob@example.org", "Bob", message("Ok", outgoing: true), ["draft": "And one more thing I wanted to say about the layout of the list", "last_message": .null]),
            row("carol@example.org", "Carol", message("See you", outgoing: true), ["muted": true])
        ]
    }
}
