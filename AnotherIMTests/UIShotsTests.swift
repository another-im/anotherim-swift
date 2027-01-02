import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The app's main surfaces drawn into PNGs, for the eye: the chat list's rows, the settings' categories,
/// Appearance with its accents, Privacy with an account's privacy pages, and the chat in two accents, light and
/// dark. The text is the simulator's (simctl ui content_size), and named in the file when it is not the default.
/// Only with UI_SHOTS_DIR set (TEST_RUNNER_UI_SHOTS_DIR for xcodebuild).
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

    /// the list's rows in every state, the networks of the gateways known
    func testTheChatList() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        // an account of its own: the networks are remembered by account, and another test's say these domains have none
        let owner = try BareJID("me@shots.example.org")
        try await Self.learnNetworks(owner)
        let items = Self.chatRows().map { ChatListItem(owner: owner, entry: $0) }
        let hits = items.filter { ["book@telegram.example.org?join", "news@telegram.example.org?join", "lena@matrix.example.org"].contains($0.entry.jid) }
            .compactMap { item in item.entry.lastMessage.map { ChatListMessageHit(owner: owner, chatJID: item.entry.jid, message: $0) } }
        XCTAssertEqual(hits.count, 3)
        func list(_ items: [ChatListItem]) -> some View {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        ChatListRow(
                            avatars: env.avatars,
                            model: ChatListRowModel(
                                item: item, today: ChatsListScreen.startOfToday,
                                isBlocked: item.entry.blocked, isAsking: true, isOpen: item.entry.jid.hasPrefix("open")
                            ),
                            onAction: { _ in }
                        )
                    }
                    ForEach(hits) { hit in
                        ChatListMessageHitRow(
                            avatars: env.avatars, hit: hit, chatName: "Found", isRoom: hit.chatJID.hasSuffix("?join"),
                            isChannel: hit.chatJID.hasPrefix("news"), query: "read", today: ChatsListScreen.startOfToday, onOpen: {}
                        )
                    }
                    Muc2HeadRow(
                        avatars: env.avatars,
                        head: Muc2Head(
                            owner: owner, room: "community@rooms.example.org", name: "Community", unread: 7, mentions: 1, mutedUnread: 0,
                            newest: items[1], from: "general"
                        ),
                        today: ChatsListScreen.startOfToday, onOpen: {}
                    )
                }
            }
            .background(SharedStyle.Colors.Background.light)
            .environmentObject(env)
        }
        // a window taller than a texture is drawn blank: the list in parts
        let parts = stride(from: 0, to: items.count, by: 9).map { Array(items[$0 ..< min($0 + 9, items.count)]) }
        let height: CGFloat = UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory ? 2700 : 1100
        for (index, part) in parts.enumerated() {
            for accent in [AppAccent.blue, .pink] {
                for (suffix, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
                    try shoot("chatlist-\(accent.rawValue)-\(suffix)-\(index + 1)", list(part).environment(\.appAccent, accent), style: style, height: height)
                }
            }
            try shoot("chatlist-wide-\(index + 1)", list(part), style: .light, height: height, width: 700)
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
        let pane = MainScreen.firstMacWindowSize.width - MainScreen.railWidth - PaneWidths.standard - 2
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

    /// Debug with no push token, then with two made up
    func testTheDebugPage() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let page = RouterView { _ in DebugSettingsScreen(accounts: []) }
            .environmentObject(env)
            .environmentObject(env.avatars)
        func both(_ name: String) throws {
            try shoot("\(name)-light", page, style: .light, height: 900)
            try shoot("\(name)-dark", page, style: .dark, height: 900)
            try shoot("\(name)-wide-light", page, style: .light, height: 900, width: 640)
        }
        try both("debug-no-token")
        await env.registerPushToken(Data((0 ..< 32).map { $0 * 7 }))
        await env.registerVoIPPushToken(Data((0 ..< 32).map { 255 - $0 * 5 }))
        try both("debug-tokens")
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
        let size = UIApplication.shared.preferredContentSizeCategory
        let suffix = size == .large ? "" : "-\(size.rawValue.replacingOccurrences(of: "UICTContentSizeCategory", with: ""))"
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name)\(suffix).png"))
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

    private nonisolated static let networks = ["telegram", "matrix", "whatsapp", "signal", "discord", "messenger", "slack", "skype", "irc", "sms", "smtp", "other"]

    /// the gateways `<network>.example.org`, as the account's server lists them
    private static func learnNetworks(_ owner: BareJID) async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            guard "\(frame.module) \(frame.method)" == "search services" else { return ["identities": []] }
            return .array(networks.map { ["jid": .string("\($0).example.org"), "identities": [["category": "gateway", "type": .string($0)]]] })
        }
        let api = TackyAPI(backend: backend)
        for network in networks {
            let known = await GatewayDomains.shared.network(of: "someone@\(network).example.org", acc: owner.rawValue, api: api)
            XCTAssertEqual(known, ChatNetwork(gatewayType: network), "the rows would be drawn with no mark")
        }
    }

    static func chatRows() -> [ChatEntry] {
        let now = Date().timeIntervalSince1970 * 1_000_000
        func row(_ jid: String, _ name: String, _ last: JSONValue, _ more: [String: JSONValue] = [:]) -> ChatEntry {
            var fields: [String: JSONValue] = ["jid": .string(jid), "name": .string(name), "last_activity": .number(now), "last_message": last]
            fields.merge(more) { _, new in new }
            return ChatEntry(.object(fields))
        }
        func room(_ jid: String, _ name: String, _ last: JSONValue, _ more: [String: JSONValue] = [:]) -> ChatEntry {
            row("\(jid)?join", name, last, ["groupchat": true, "kind": "muc", "room_state": "joined"].merging(more) { _, new in new })
        }
        func sent(_ body: String, server: String, remote: String = "") -> JSONValue {
            message(body, outgoing: true, extra: ["server_status": .string(server), "remote_status": .string(remote)])
        }
        let questions = [
            row("mari@example.org/phone", "Mari Kask", .null, ["kind": "secret", "peer": "mari@example.org", "otr_state": "pending", "presence": "available"]),
            room("design@rooms.example.org", "Design team", .null, ["invited": true, "room_state": ""]),
            room("nameless@rooms.example.org", "", .null, ["invited": true, "room_state": ""]),
            row("anna.w@example.net", "Anna Weber", message("", extra: ["content": ["type": "subscription_request"]]), ["name_source": "carried", "unread": 1])
        ]
        let states = [
            row("pavel@another.im", "Pavel", sent("sending", server: "pending"), ["presence": "available"]),
            row("mira@another.im", "Mira", sent("sent", server: "sent"), ["presence": "chat"]),
            row("oleg@another.im", "Oleg", sent("delivered", server: "sent", remote: "delivered"), ["presence": "away"]),
            row("lena@matrix.example.org", "Lena", sent("read", server: "sent", remote: "read"), ["presence": "xa"]),
            row("reed@telegram.example.org", "Reed", sent("failed", server: "failed"), ["presence": "dnd"]),
            row("igor@example.org", "Igor", .null, ["draft": "And one more thing I wanted to say about the layout of the list"]),
            row("ann@example.org", "Ann", message("A message that went in the clear and is long enough to wrap onto the second line", encrypted: false)),
            row("spam@example.org", "Blocked", message("You have won"), ["blocked": true, "presence": "available"]),
            row("nina@example.org", "Nina", message("Call me"), ["marked_unread": true])
        ]
        // a room's default is mentions only: the count pale, the "@" not
        let rooms = [
            room("team@conference.another.im", "another.im team", message("tomorrow at ten", extra: ["nick": "Ann"]), ["unread": 12, "unread_mentions": 1, "muted": true, "notify": "mentions"]),
            room("edited@conference.another.im", "Edited", message("the build", extra: ["nick": "Ann"]), ["unread": 5, "unread_mentions": 3, "unread_again": 1, "notify": "all"]),
            room("book@telegram.example.org", "Book club", message("who has read it?", extra: ["nick": "Mira"]), ["unread": 18, "muted": true, "notify": "none"]),
            room("news@telegram.example.org", "News of the city", message("The bridge is closed until Monday"), ["channel": true, "unread": 4]),
            room("releases@rooms.example.org", "Releases", message("1.9 is out"), ["channel": true]),
            room("joining@rooms.example.org", "Joining", message("hello"), ["room_state": "joining"]),
            room("off@rooms.example.org", "Disconnected", message("hello"), ["room_state": "disconnected"]),
            room("error@rooms.example.org", "Refused", message("hello"), ["room_state": "error"])
        ]
        let rest = [
            row("me@example.org", "", message("milk, bread"), ["self": true, "pinned": 1, "presence": "available"]),
            row("pinned@example.org", "Pinned and online", message("on a tinted ground"), ["pinned": 1, "presence": "available"]),
            room("pinned@rooms.example.org", "Pinned group", message("on a tinted ground"), ["pinned": 1]),
            row("open@telegram.example.org", "Open in the wide window", sent("read", server: "sent", remote: "read"), ["presence": "available"]),
            row("mira@another.im/phone", "Mira", .null, ["kind": "secret", "peer": "mira@another.im", "otr_state": "encrypted", "presence": "available"]),
            row("mira@telegram.example.org/phone", "Mira on Telegram, OTR", .null, ["kind": "secret", "peer": "mira@telegram.example.org", "otr_state": "encrypted"]),
            row("911+e2e-7@telegram.example.org", "Reed, Telegram secret", message("the norm is eaten"), ["kind": "mtproto"]),
            row("stranger@telegram.example.org", "A stranger behind a gateway", message("hello"), ["name_source": "carried"]),
            row("long@telegram.example.org", "Constantin Zabolotsky-Vetrov of the long name", message("The documents are sent"))
        ]
        let others = networks.dropFirst(2).map { row("someone@\($0).example.org", $0, message("through \($0)")) }
        return states + questions + rooms + rest + others
    }
}
