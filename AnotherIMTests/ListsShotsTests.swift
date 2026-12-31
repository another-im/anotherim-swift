import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The shell's lists drawn into PNGs from fake data, for the eye: the chat list (with a row's menu), the phone's
/// floating bar, light and dark and at the largest text. Only with LISTS_SHOTS_DIR set (TEST_RUNNER_LISTS_SHOTS_DIR for xcodebuild).
@MainActor
final class ListsShotsTests: XCTestCase {
    private var dir: URL!
    private let account = "me@example.org"
    /// the last environment's backend, to emit its events
    private var transport = FakeTransport()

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
    private func environment(root: RootState = .loading, _ answer: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> AppEnvironment {
        let account = account
        let transport = FakeTransport()
        self.transport = transport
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
        let env = AppEnvironment.makeForTesting(transport: transport, rootState: root)
        try await env.xmppRuntime().start()
        return env
    }

    /// light, dark, and light at the largest text
    private func shoot(_ name: String, env: AppEnvironment, width: CGFloat = 402, height: CGFloat = 874, prepare: (UIWindow) -> Void = { _ in }, @ViewBuilder _ screen: @escaping () -> some View) throws {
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
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = host
            window.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            prepare(window)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name)-\(suffix).png"))
        }
    }
}

extension ListsShotsTests {
    /// the folders' list, resting and in Edit, a folder's form, new and full, its picker, and a tab's menu
    func testTheFolders() async throws {
        let store = FakeSyncStore([TackyAPI.workspacesKey: #"""
        {"workspaces":[{"id":"a","name":"Family","ts":1,"filter":{"groups":["Family"]}},{"id":"b","name":"Work","ts":1,"filter":{\#
        "types":["people","groups"],"accounts":["me@example.org"],"domains":["*.work.example"],"chats":["ann@example.org","gone@example.org"],\#
        "skip_types":["bots"],"exclude":["team@conference.example.org"],"muted":false,"kind":"muc"}},{"id":"c","name":"Telegram","ts":1,"filter":{"domains":["telegram.example.org"]}}]}
        """#])
        let ann: JSONValue = ["jid": "ann@example.org", "name": "Ann", "last_activity": 9, "groups": ["Family", "Friends"]]
        let team: JSONValue = ["jid": "team@conference.example.org?join", "name": "Team", "last_activity": 8, "groupchat": true, "kind": "muc"]
        let rows = JSONValue.array(UIShotsTests.chatRows().map(\.raw) + [ann, team])
        let env = try await environment { frame in
            store.reply(frame) ?? ("\(frame.module) \(frame.method)" == "chatlist get" ? rows : nil)
        }
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        transport.emit("sync", "Synced", ["acc": .string(account)])
        await waitUntil { await MainActor.run { model.hasAnyChats && model.ownFolders.count == 3 } }
        let work = try XCTUnwrap(model.ownFolders.first { $0.id == "b" })
        try shoot("folders-list", env: env) { ChatFoldersList(viewModel: model, isEditing: false) }
        try shoot("folders-edit", env: env) { ChatFoldersList(viewModel: model, isEditing: true) }
        try shoot("folder-new", env: env) { ChatFolderEditor(viewModel: model, folder: nil) }
        try shoot("folder-full", env: env) { ChatFolderEditor(viewModel: model, folder: work) }
        try shoot("folder-full-end", env: env, prepare: Self.scrollToEnd) { ChatFolderEditor(viewModel: model, folder: work) }
        try shoot("folder-full-narrow", env: env, width: 320) { ChatFolderEditor(viewModel: model, folder: work) }
        for (name, side) in [("add", ChatFolderRules.Side.shown), ("leave-out", .leftOut)] {
            try shoot("folder-\(name)", env: env) { ChatFolderPicker(viewModel: model, side: side, rules: model.rules(ofFolder: "b")) { _ in } }
        }
        try shoot("folder-add-end", env: env, prepare: Self.scrollToEnd) {
            ChatFolderPicker(viewModel: model, side: .shown, rules: model.rules(ofFolder: "b")) { _ in }
        }
        try shoot("folder-strip", env: env) { ChatsListScreen(viewModel: model, onNewChat: {}) }
        for (suffix, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
            try await shootTheChatsTabHeld("chats-tab-held-\(suffix)", env: env, style: style, size: size)
        }
        let screen = ChatsListScreen(viewModel: model, onNewChat: {})
        try shoot("folder-menu", env: env) {
            VStack(spacing: 40) {
                KitMenuPanel(entries: screen.folderMenu("b")) {}
                KitMenuPanel(entries: screen.folderMenu("all")) {}
            }
            .padding(40)
        }
    }

    /// the question on a new account, the account page's switch, on and off, and the sign-out's tick
    func testTheFoldersAccounts() async throws {
        let account = account
        let env = try await environment(root: .main) { frame in
            "\(frame.module) \(frame.method)" == "setting get" ? "" : nil
        }
        let records = try await env.reloadAccounts()
        let record = try XCTUnwrap(records.first)
        let page = AccountSettingsViewModel(appEnv: env, account: record)
        await page.activate()
        for isOn in [true, false] {
            await page.setSyncsFolders(isOn)
            try shoot("folder-sync-\(isOn ? "on" : "off")", env: env, height: 1500) { AccountSettingsScreen(viewModel: page) }
        }
        try shoot("folder-sign-out", env: env) { AccountRemovalSheet(folders: .init(count: 2)) { _ in } }

        try await env.api().setFoldersApart(account, .asked)
        await env.askFolderSync()
        XCTAssertEqual(env.folderSyncQuestion, record.bareJID)
        for (suffix, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = style
            window.rootViewController = UIHostingController(rootView: Color(.systemGroupedBackground).ignoresSafeArea().modifier(FolderSyncQuestion(env: env)))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertNotNil(window.rootViewController?.presentedViewController)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("folder-question-\(suffix).png"))
            window.isHidden = true
        }
    }

    /// two accounts in one list, a stranger's notice for each, then split; the menu of the first folder, where the tick is
    func testOneListOverTwoAccounts() async throws {
        let accounts = ["norma@example.org", "vtoraya@example.org"]
        let now = Date().timeIntervalSince1970 * 1_000_000
        func row(_ jid: String, _ name: String, _ minutesAgo: Double, _ words: String, nick: String = "", unread: Double = 0, pinned: Double = 0) -> JSONValue {
            let isRoom = !nick.isEmpty
            let chat = JSONValue.string(isRoom ? "\(jid)@conference.example.org?join" : "\(jid)@example.org")
            let stamp = JSONValue.number(now - minutesAgo * 60_000_000)
            return [
                "jid": chat, "name": .string(name), "last_activity": stamp, "unread": .number(unread), "pinned": .number(pinned),
                "groupchat": .bool(isRoom), "kind": isRoom ? "muc" : "chat", "autojoin": .bool(isRoom), "room_state": isRoom ? "joined" : "",
                "last_message": [
                    "id": .string(jid), "timestamp": stamp, "jid": chat, "nick": .string(nick), "from_jid": chat,
                    "content": ["type": "text", "body": .string(words)]
                ]
            ]
        }
        let lists: [String: JSONValue] = [
            accounts[0]: [
                row("razdacha", "Отдел раздачи", 190, "Завтра выдают в девять, не опаздывать", nick: "кладовщик", pinned: 1),
                row("sosed", "Сосед", 9, "Опять стучат. Норму принёс?", unread: 1), row("master", "Мастер цеха", 31, "Съел, расписался, ушёл"),
                row("mama", "Мама", 75, "Кушай, пока не остыло, и шапку надень"), row("dacha", "Дачники", 1680, "Рассада взошла, норма нет", nick: "агроном", unread: 4),
                row("norma", "", 95, "Купить крышки")
            ],
            accounts[1]: [
                row("lena", "Лена", 2, "Ты свою уже съел? Я ещё нет", unread: 2), row("podezd", "Подъезд 4", 14, "Кто оставил пакет у лифта? Он тёплый", nick: "лифтёр", unread: 37),
                row("sosed", "Сосед", 48, "Стучите тише, я ем"), row("buh", "Бухгалтерия и справки", 1560, "Справка о съеденном готова"),
                row("vtoraya", "", 100, "Пароль от подъезда у лифтёра")
            ]
        ]
        let env = try await environment { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": .array(accounts.map(JSONValue.string))
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "chatlist get": lists[frame.args["acc"].stringValue]
            default: nil
            }
        }
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        await waitUntil { await MainActor.run { model.listed.accounts.count == 2 } }
        try shoot("one-list", env: env) { ChatsListScreen(viewModel: model, onNewChat: {}) }
        await model.setSplit(model.folders[0], true)
        try shoot("split", env: env) { ChatsListScreen(viewModel: model, onNewChat: {}) }
        await model.setSplit(model.folders[0], false)
        for account in accounts {
            transport.emit("message", "Blocked", ["acc": .string(account), "from": "prodam-normu@spam.example", "reason": "stranger"])
        }
        let owners = try accounts.map { try BareJID($0) }
        await waitUntil { await MainActor.run { owners.allSatisfy { !model.blockedStrangers.rows($0).isEmpty } } }
        try shoot("one-list-strangers", env: env) { ChatsListScreen(viewModel: model, onNewChat: {}) }
        for (suffix, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            try await shootTheChatsTabHeld("folder-held-\(suffix)", env: env, style: style, size: .large, inStrip: true)
        }
        let screen = ChatsListScreen(viewModel: model, onNewChat: {})
        await model.setSplit(model.folders[0], true)
        try shoot("folder-menu-split", env: env) {
            VStack(spacing: 40) {
                KitMenuPanel(entries: screen.folderMenu("all")) {}
                KitMenuPanel(entries: ChatFolderMenu.entries(of: ChatListFolder(id: "own", name: "Work", builtin: false), in: model, onSheet: { _ in }, onDelete: { _ in })) {}
            }
            .padding(40)
        }
    }

    /// the Chats tab of the bar, or the strip's first folder, held by its own recognizer: the window and the menu's over it
    private func shootTheChatsTabHeld(
        _ name: String, env: AppEnvironment, style: UIUserInterfaceStyle, size: DynamicTypeSize, inStrip: Bool = false
    ) async throws {
        let shell = Shell(env: env)
        await shell.activate()
        let host = UIHostingController(rootView: RouterView { _ in shell.screen(.chats) }
            .environmentObject(env)
            .environmentObject(env.avatars)
            .environment(\.dynamicTypeSize, size))
        host.overrideUserInterfaceStyle = style
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.backgroundColor = .systemBackground
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1.5))
        let before = Set(scene.windows.map(ObjectIdentifier.init))
        let holds = (window.gestureRecognizers ?? []).compactMap { $0 as? KitHoldRecognizer }
        let place = { (hold: KitHoldRecognizer) in hold.anchor.map { $0.convert($0.bounds, to: nil) } ?? .zero }
        let tabs = holds.filter { place($0).width < SharedStyle.Rail.width * 1.5 && place($0).width > 0 }
        let folders = tabs.filter { place($0).minY < 250 }
        let hold = try XCTUnwrap(inStrip ? folders.min { place($0).minX < place($1).minX } : tabs.max { place($0).minY < place($1).minY }, "no hold on the tab")
        hold.onHold()
        try await Task.sleep(for: .seconds(1.5))
        let covers = scene.windows.filter { !before.contains(ObjectIdentifier($0)) }
        XCTAssertFalse(covers.isEmpty, "no menu")
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            for shown in [window] + covers { shown.drawHierarchy(in: shown.bounds, afterScreenUpdates: true) }
        }
        (covers + [window]).forEach { $0.isHidden = true }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}

extension ListsShotsTests {
    /// the phone's shell: the floating bar over each tab, scrolled to its last row; the line and the strips under the
    /// folders; the empty states; a chat pushed over the bar
    func testTheShell() async throws {
        let now = Date().timeIntervalSince1970 * 1_000_000
        let extra = (0 ..< 14).map { index -> JSONValue in
            let stamp = JSONValue.number(now - Double(index + 1) * 60_000_000)
            let jid = JSONValue.string("person\(index)@example.org")
            return ["jid": jid, "name": .string("Person \(index)"), "last_activity": stamp, "unread": index == 3 ? 2 : 0]
        }
        let rows = JSONValue.array(UIShotsTests.chatRows().map(\.raw) + extra)
        let roster = JSONValue.array((0 ..< 24).map { ["jid": .string("person\($0)@example.org"), "name": .string("Person \($0)"), "subscription": "both", "groups": []] })
        let history = JSONValue.array((0 ..< 24).map { index in
            [
                "timestamp": .number(now - Double(index) * 60_000_000), "jid": .string("person\(index)@example.org"), "id": .string("call-\(index)"),
                "content": ["type": "call", "state": index < 2 ? "missed" : "ended", "direction": "in", "duration_ms": 70_000]
            ]
        })
        let device: JSONValue = ["device": 77, "active": true, "online": true, "label": "Gajim on the laptop", "trust": "undecided"]
        let env = try await environment { frame in
            switch "\(frame.module) \(frame.method)" {
            case "chatlist get": rows
            case "roster get": roster
            case "calls history": history
            case "verify undecided": [device]
            default: nil
            }
        }
        let models = Shell(env: env)
        await models.activate()
        await waitUntil { await MainActor.run { models.chats.hasAnyChats && models.calls.hasLoaded && models.contacts.hasLoaded } }
        for tab in MainTab.bar {
            try shoot("shell-\(tab)", env: env) { models.screen(tab) }
            try shoot("shell-\(tab)-end", env: env, prepare: Self.scrollToEnd) { models.screen(tab) }
        }
        try shoot("shell-narrow", env: env, width: 320) { models.screen(.chats) }
        models.chats.isSearchOpen = true
        models.chats.searchString = "pa"
        try shoot("shell-search", env: env) { models.screen(.chats) }
        models.chats.searchString = "nobody of that name"
        try shoot("shell-search-empty", env: env) { models.screen(.chats) }
        models.chats.searchString = ""
        models.chats.isSearchOpen = false
        for accent in [AppAccent.orange, .purple] {
            try shoot("shell-accent-\(accent)", env: env) { models.screen(.chats).environment(\.appAccent, accent) }
        }
        transport.emit("message", "CatchupStarted", ["acc": .string(account), "jid": ""])
        await waitUntil { await MainActor.run { models.chats.isSynchronizing } }
        try shoot("shell-syncing", env: env) { models.screen(.chats) }
        for name in ["stranger", "spam", "more-spam", "still-more"] {
            transport.emit("message", "Blocked", ["acc": .string(account), "from": .string("\(name)@example.net"), "reason": "stranger"])
        }
        let owner = try BareJID(account)
        await waitUntil { await MainActor.run { models.chats.blockedStrangers.rows(owner).count == 4 } }
        env.storageNotices.handle(XMPPEvent(TackyEvent(module: "storage", name: "Upgrading", args: ["acc": .string(account), "done": 42, "total": 100, "step": "index"])))
        await env.ownVerify.readUndecided(owner)
        try shoot("shell-notices", env: env) { models.screen(.chats) }
        try shoot("shell-pushed", env: env) {
            PushedChat(shell: models) {
                ChatViewModel(appEnv: env, owner: owner, peer: owner)
            }
        }
    }

    func testTheEmptyShell() async throws {
        let read = JSONValue.array([["jid": "ann@example.org", "name": "Ann", "last_activity": .number(Date().timeIntervalSince1970 * 1_000_000)]])
        for (name, rows) in [("none", JSONValue.array([])), ("folder", read)] {
            let env = try await environment { "\($0.module) \($0.method)" == "chatlist get" ? rows : nil }
            let models = Shell(env: env)
            await models.activate()
            await waitUntil { await MainActor.run { models.chats.hasLoaded } }
            guard name == "folder" else {
                try shoot("shell-empty-none", env: env) { models.screen(.chats) }
                continue
            }
            for folder in [ChatListFolder.unreadID, ChatListFolder.groupsID] {
                models.chats.selectFolder(folder)
                try shoot("shell-empty-\(folder)", env: env) { models.screen(.chats) }
            }
        }
    }

    private static func scrollToEnd(_ window: UIWindow) {
        guard let scroll = scrollView(in: window) else { return }
        // a lazy list grows as it is scrolled
        for _ in 0 ..< 4 {
            let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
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

/// the narrow window's tabs with their models, as `MainScreen` holds them
@MainActor
final class Shell {
    let contacts: ContactsListViewModel
    let chats: ChatsListViewModel
    let calls: CallsListViewModel
    let settings: SettingsViewModel

    init(env: AppEnvironment) {
        contacts = ContactsListViewModel(appEnv: env)
        chats = ChatsListViewModel(appEnv: env)
        calls = CallsListViewModel(appEnv: env)
        settings = SettingsViewModel(appEnv: env)
    }

    func activate() async {
        await chats.activate()
        await calls.activate()
        await contacts.activate()
    }

    func screen(_ tab: MainTab, onReselect: @escaping (MainTab) -> Void = { _ in }) -> some View {
        ShellScreen(shell: self, tab: tab, onReselect: onReselect)
    }
}

private struct ShellScreen: View {
    let shell: Shell
    @State var tab: MainTab
    let onReselect: (MainTab) -> Void

    var body: some View {
        MainTabScreen(
            selectedTab: $tab,
            contacts: shell.contacts,
            chats: shell.chats,
            calls: shell.calls,
            settings: shell.settings,
            onReselect: onReselect,
            chatsMenu: { ChatFolderMenu.entries($0, active: $1, unread: shell.chats.unreadCount, onSelect: { _ in }, onEdit: {}) }
        )
        .environment(\.horizontalSizeClass, .compact)
    }
}

private struct PushedChat: View {
    @Environment(\.router) private var router
    let shell: Shell
    let chat: () -> ChatViewModel

    var body: some View {
        shell.screen(.chats)
            .onAppear { router.showChat(in: nil, chat()) }
    }
}
