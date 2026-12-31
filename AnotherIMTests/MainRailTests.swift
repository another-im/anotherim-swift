import SwiftUI
import XCTest
@testable import AnotherIM

/// The wide window: the folders in the rail, each with its icon, and the tabs' bar at the foot of the list column.
/// Drawn into PNGs too, only with LISTS_SHOTS_DIR set.
@MainActor
final class MainRailTests: XCTestCase {
    private nonisolated static let account = "me@rail.example"
    private var transport = FakeTransport()
    private var apps: [WebxdcFakeApp] = []

    func testAFoldersIcon() throws {
        func own(_ filter: JSONValue, network: ChatNetwork? = nil) -> ChatFolderIcon {
            ChatListFolder(TackyTypes.Tag(builtin: false, filter: TackyTypes.TagFilter(fromWire: filter), id: "a", name: "Work"), network: network).icon
        }
        XCTAssertEqual(own([:]), .folder)
        XCTAssertEqual(own(["symbol": " "]), .folder)
        XCTAssertEqual(own([:], network: .signal), .network(.signal))
        XCTAssertEqual(own(["symbol": "⚙"], network: .signal), .glyph("⚙\u{FE0E}"), "the one picked in anotherim-js")
        XCTAssertEqual(own(["symbol": "☀\u{FE0F}"]), .glyph("☀\u{FE0E}"), "never a colour emoji")
        let builtIn = ["all", "unread", "groupchats"].map {
            ChatListFolder(TackyTypes.Tag(builtin: true, filter: TackyTypes.TagFilter(fromWire: [:]), id: $0, name: "")).icon
        }
        XCTAssertEqual(builtIn, ChatListFolder.builtIn.map(\.icon))
    }

    func testTheRailHoldsTheFoldersAndTheListEndsOverTheBar() async throws {
        let env = try await environment()
        let window = try show(env, style: .light, size: .large)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(3))
        let rail = holds(in: window).filter { $0.midX < MainScreen.railWidth }
        XCTAssertEqual(rail.count, 7, "All, Unread, Groups, Telegram, WhatsApp and the two own")
        let bar = try XCTUnwrap(holds(in: window).first { $0.midX > MainScreen.railWidth && $0.width < SharedStyle.Rail.width * 1.5 }, "the Chats tab")
        XCTAssertGreaterThan(bar.minY, window.bounds.midY)
        XCTAssertLessThan(bar.maxX, MainScreen.railWidth + PaneWidths.standard, "over the list, not the chat")
        let list = try XCTUnwrap(Self.descendants(of: window).compactMap { $0 as? UIScrollView }.first {
            abs($0.bounds.width - PaneWidths.standard) < 1 && $0.bounds.height > window.bounds.height / 2
        })
        XCTAssertGreaterThanOrEqual(list.adjustedContentInset.bottom, window.bounds.maxY - bar.minY)
    }

    func testAnAppPutAsideTakesItsRoomFromTheListAlone() async throws {
        let env = try await environment()
        let window = try show(env, style: .light, size: .large)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(3))
        func columns() -> (rail: CGRect, tabs: CGRect) {
            let all = holds(in: window)
            return (all.first { $0.midX < MainScreen.railWidth } ?? .zero, all.first { $0.midX > MainScreen.railWidth } ?? .zero)
        }
        let before = columns()
        let runner = try await putAside(in: env)
        try await Task.sleep(for: .seconds(1))
        let after = columns()
        XCTAssertGreaterThanOrEqual(before.tabs.minY - after.tabs.minY, WebxdcBar.height - SharedStyle.Space.x12, "the tabs' bar makes room")
        XCTAssertEqual(after.rail, before.rail)
        runner.stop()
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(columns().tabs, before.tabs)
    }

    func testTheListIsAsWideAsItWasLeft() async throws {
        let key = "MainScreen.listWidth"
        let before = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(280, forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        let window = try show(try await environment(), style: .light, size: .large)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(Self.descendants(of: window).contains {
            $0 is UIScrollView && abs($0.bounds.width - 280) < 1 && $0.bounds.height > window.bounds.height / 2
        })
    }

    func testAnAppStandsBesideAnyChatAndGivesItsPlaceToTheInfo() async throws {
        let env = try await environment()
        let pane = ChatPane()
        pane.show(try chat(1, env))
        let window = try show(env, pane: pane, width: 1366, style: .light, size: .large)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(2))
        pane.toggleInfo()
        try await Task.sleep(for: .seconds(1))
        var links: [URL] = []
        let runner = try await open(in: env, doors: WebxdcDoors(openLink: { links.append($0) }))
        try await Task.sleep(for: .seconds(1))
        let page = try XCTUnwrap(runner.webView)
        func place() -> CGRect { page.window == nil ? .null : page.convert(page.bounds, to: window) }
        XCTAssertEqual(place().width, PaneWidths.standard)
        XCTAssertEqual(place().maxX, window.bounds.maxX)
        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertFalse(pane.showsInfo, "one place for both")

        pane.show(try chat(2, env))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(place().width, PaneWidths.standard, "it is no chat's")
        XCTAssertFalse(runner.isMinimized)

        let link = Task { await runner.openLink(try XCTUnwrap(URL(string: "xmpp:bob@rail.example"))) }
        try await Task.sleep(for: .milliseconds(200))
        runner.reply("")
        try await link.value
        XCTAssertEqual(links.count, 1)
        XCTAssertFalse(runner.isMinimized, "the chat it opens is beside it")

        pane.close()
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(pane.chat)
        XCTAssertFalse(runner.isMinimized)
        XCTAssertEqual(place().width, PaneWidths.standard, "it stays with no chat beside it")
        pane.show(try chat(2, env))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(place().width, PaneWidths.standard)
        XCTAssertIdentical(runner.webView, page)

        pane.toggleInfo()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(runner.isMinimized)
        XCTAssertTrue(pane.showsInfo)
        XCTAssertNil(page.window)
        runner.restore()
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(pane.showsInfo)
        XCTAssertEqual(place().width, PaneWidths.standard)

        // no room beside the chat: over the window, and back
        window.frame.size.width = 1000
        try await Task.sleep(for: .seconds(2))
        XCTAssertNotNil(window.rootViewController?.presentedViewController)
        XCTAssertEqual(place().width, 1000)
        window.frame.size.width = 1366
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertEqual(place().width, PaneWidths.standard)
        runner.stop()
    }

    func testAFolderPickedBringsTheChatsUpAndPickedAgainGoesToTheTop() async throws {
        let chats = ChatsListViewModel(appEnv: try await environment())
        var tab = MainTab.contacts
        let rail = MainRail(selectedTab: Binding(get: { tab }, set: { tab = $0 }), chats: chats)
        chats.isSearchOpen = true
        rail.pick(ChatListFolder.unreadID)
        XCTAssertEqual(tab, .chats)
        XCTAssertEqual(chats.activeFolderID, ChatListFolder.unreadID)
        XCTAssertFalse(chats.isSearchOpen, "a search looks past the folders")
        XCTAssertEqual(chats.folderTopRequests, 0)
        rail.pick(ChatListFolder.unreadID)
        XCTAssertEqual(chats.folderTopRequests, 1)
        tab = .settings
        rail.pick(ChatListFolder.unreadID)
        XCTAssertEqual(tab, .chats)
        XCTAssertEqual(chats.folderTopRequests, 1, "only brought up")
    }

    func testTheShots() async throws {
        guard let path = ProcessInfo.processInfo.environment["LISTS_SHOTS_DIR"] else { throw XCTSkip("no LISTS_SHOTS_DIR") }
        let dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (suffix, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
            for tab in MainTab.bar {
                let window = try show(try await environment(folder: "a"), tab: tab, style: style, size: size)
                try await Task.sleep(for: .seconds(3))
                try Self.draw([window]).write(to: dir.appendingPathComponent("wide-\(tab)-\(suffix).png"))
                defer { window.isHidden = true }
                guard tab == .chats else { continue }
                let scene = try XCTUnwrap(window.windowScene)
                let before = Set(scene.windows.map(ObjectIdentifier.init))
                let folders = recognizers(in: window).filter { place($0).midX < MainScreen.railWidth }.sorted { place($0).minY < place($1).minY }
                try XCTUnwrap(folders.last).onHold()
                try await Task.sleep(for: .seconds(1.5))
                let covers = scene.windows.filter { !before.contains(ObjectIdentifier($0)) }
                XCTAssertFalse(covers.isEmpty, "no menu")
                try Self.draw([window] + covers).write(to: dir.appendingPathComponent("wide-folder-held-\(suffix).png"))
                covers.forEach { $0.isHidden = true }
            }
        }
    }

    // MARK: - The window

    private func environment(folder: String = ChatListFolder.allID) async throws -> AppEnvironment {
        let store = FakeSyncStore([TackyAPI.workspacesKey: #"""
        {"workspaces":[{"id":"a","name":"Family","ts":1,"filter":{"groups":["Family"]}},{"id":"b","name":"Work projects","ts":1,"filter":{"symbol":"⚙","types":["groups"]}}]}
        """#])
        let now = Date().timeIntervalSince1970 * 1_000_000
        func person(_ index: Int) -> JSONValue {
            let domain = index % 7 == 2 ? "telegram.rail.example" : index % 11 == 3 ? "whatsapp.rail.example" : "rail.example"
            return [
                "jid": .string("person\(index)@\(domain)"), "name": .string("Person \(index)"), "last_activity": .number(now - Double(index) * 60_000_000),
                "unread": .number(index % 5 == 2 ? 3 : 0), "groups": index % 4 == 1 ? ["Family"] : [],
                "last_message": ["id": .string("m\(index)"), "timestamp": .number(now), "content": ["type": "text", "body": .string("Message number \(index)")]]
            ]
        }
        let rows = JSONValue.array((0 ..< 24).map(person))
        let calls = JSONValue.array((0 ..< 6).map { index in
            [
                "timestamp": .number(now - Double(index) * 60_000_000), "jid": .string("person\(index)@rail.example"), "id": .string("call-\(index)"),
                "content": ["type": "call", "state": index < 2 ? "missed" : "ended", "direction": "in", "duration_ms": 70000]
            ]
        })
        let services: JSONValue = .array(["telegram", "whatsapp"].map {
            ["jid": .string("\($0).rail.example"), "features": ["jabber:iq:register"], "identities": [["category": "gateway", "type": .string($0)]]]
        })
        let transport = FakeTransport()
        self.transport = transport
        transport.answerRequests { frame in
            if let answer = store.reply(frame) { return answer }
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(Self.account)]
            case "account get": return ["jid": .string(Self.account), "enabled": true]
            case "chatlist get", "roster get": return rows
            case "calls history": return calls
            case "search services": return services
            case "gateway registration": return ["registered": true]
            case "blocking list": return []
            case "setting get" where frame.args["key"].stringValue == TackyAPI.activeFolderSetting: return .string(folder)
            case "nick get", "setting get": return ""
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport, rootState: .main)
        try await env.xmppRuntime().start()
        _ = try await env.reloadAccounts()
        return env
    }

    private func chat(_ person: Int, _ env: AppEnvironment) throws -> ChatViewModel {
        let peer = "person\(person)@rail.example"
        return ChatViewModel(
            appEnv: env, owner: try BareJID(Self.account), peer: try BareJID(peer), entry: ChatEntry(["jid": .string(peer), "name": .string("Person \(person)")])
        )
    }

    private func open(in env: AppEnvironment, doors: WebxdcDoors = WebxdcDoors()) async throws -> WebxdcRunner {
        let app = WebxdcFakeApp(thread: UUID().uuidString)
        let others = transport.onSend
        app.serve(transport)
        let own = transport.onSend
        transport.onSend = { frame in (frame.module == "webxdc" ? own : others)?(frame) }
        let card = env.webxdc.card(try XCTUnwrap(WebxdcPlace(message: app.message, account: app.account, chat: app.chat)))
        let opened = try await env.webxdc.open(card, path: "/quiz.xdc", sender: "from Bob", doors: doors)
        apps.append(app)
        return try XCTUnwrap(opened)
    }

    private func putAside(in env: AppEnvironment) async throws -> WebxdcRunner {
        let runner = try await open(in: env)
        runner.minimize()
        let app = try XCTUnwrap(apps.last)
        app.updates = [["serial": 1, "is_own": false]]
        await runner.noteUpdate(1)
        return runner
    }

    private func show(_ env: AppEnvironment, tab: MainTab = .chats, pane: ChatPane? = nil, width: CGFloat? = nil, style: UIUserInterfaceStyle, size: DynamicTypeSize) throws -> UIWindow {
        let host = UIHostingController(
            rootView: MainScreen(appEnv: env, selectedTab: tab, pane: pane)
                .environmentObject(env)
                .environmentObject(env.avatars)
                .environment(\.dynamicTypeSize, size)
        )
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        // a phone's is drawn past its screen
        let size = MainScreen.firstMacWindowSize
        window.frame.size = CGSize(width: window.frame.width < MainScreen.wideWidth ? size.width : window.frame.width, height: min(window.frame.height, size.height))
        if let width { window.frame.size.width = width }
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        let transport = transport
        Task {
            try? await Task.sleep(for: .seconds(1))
            transport.emit("conn", "State", ["acc": .string(Self.account), "state": "connected"])
            transport.emit("sync", "Synced", ["acc": .string(Self.account)])
        }
        return window
    }

    private func recognizers(in window: UIWindow) -> [KitHoldRecognizer] {
        (window.gestureRecognizers ?? []).compactMap { $0 as? KitHoldRecognizer }
    }

    private func place(_ hold: KitHoldRecognizer) -> CGRect {
        hold.anchor.map { $0.convert($0.bounds, to: nil) } ?? .zero
    }

    private func holds(in window: UIWindow) -> [CGRect] {
        recognizers(in: window).map(place).filter { $0.width > 0 }
    }

    private static func draw(_ windows: [UIWindow]) throws -> Data {
        let image = UIGraphicsImageRenderer(bounds: windows[0].bounds).image { _ in
            for window in windows { window.drawHierarchy(in: window.frame, afterScreenUpdates: true) }
        }
        return try XCTUnwrap(image.pngData())
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
