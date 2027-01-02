import Foundation
import XCTest
@testable import AnotherIM

/// The chat list's own tab for each connected bridge: made here from the rows and the gateways' answers, never synced.
@MainActor
final class ChatBridgeTabsTests: XCTestCase {
    /// the gateways' answers are kept for the session: each test has a server of its own
    private var server = ""
    private var account: String { "me@\(server)" }
    private var telegram: String { "telegram.\(server)" }
    private var whatsapp: String { "whatsapp.\(server)" }

    /// the questions no server answers, until `clear`
    private final class Refusals: @unchecked Sendable {
        private let lock = NSLock()
        private var methods: Set<String>

        init(_ methods: Set<String> = []) {
            self.methods = methods
        }

        func holds(_ method: String) -> Bool {
            lock.withLock { methods.contains(method) }
        }

        func clear() {
            lock.withLock { methods = [] }
        }
    }

    /// each kind of chat tackygram has, by its address there
    private func telegramChats(_ domain: String) -> [JSONValue] {
        [
            row(domain), row("123@\(domain)"), row("-123@\(domain)?join", fields: ["groupchat": true]),
            row("-100123@\(domain)?join", fields: ["groupchat": true, "channel": true]),
            row("-100124.7@\(domain)?join", fields: ["groupchat": true, "mux_room": .string("-100124@\(domain)")]),
            row("-100124.voice@\(domain)?join", fields: ["groupchat": true]),
            row("123+e2e-9@\(domain)", fields: ["kind": "mtproto", "peer": .string("123@\(domain)")]),
            row("-123@\(domain)/tg")
        ]
    }

    private func row(_ jid: String, unread: Int = 0, fields: TackyArgs = [:]) -> JSONValue {
        .object(["jid": .string(jid), "last_activity": 5, "unread": .number(Double(unread))].merging(fields) { $1 })
    }

    private func service(_ jid: String, _ type: String, registers: Bool = true) -> JSONValue {
        ["jid": .string(jid), "features": registers ? ["jabber:iq:register"] : [], "identities": [["category": "gateway", "type": .string(type)]]]
    }

    private func model(
        _ name: String, rows: [JSONValue], services: [JSONValue], unlinked: Set<String> = [], folders: String = "", settings: [String: String] = [:],
        gatewaysElsewhere: [String: String] = [:], others: [String: [JSONValue]] = [:], refused: Refusals = Refusals(), online: Bool = true
    ) async throws -> (ChatsListViewModel, FakeTransport) {
        server = name
        let account = account
        let store = FakeSyncStore(folders.isEmpty ? [:] : [TackyAPI.workspacesKey: folders])
        let transport = FakeTransport()
        transport.answerRequests { frame in
            if let answer = store.reply(frame) { return answer }
            let owner = frame.args["acc"].stringValue
            let elsewhere = gatewaysElsewhere[frame.args["jid"].stringValue]
            switch "\(frame.module) \(frame.method)" {
            case "account list": return .array(([account] + others.keys.sorted()).map(JSONValue.string))
            case "account get": return ["jid": .string(owner.isEmpty ? account : owner), "enabled": true]
            case "blocking list": return []
            case "chatlist get": return .array(others[owner] ?? rows)
            case "search services": return .array(others[owner] == nil ? services : [])
            case "gateway registration": return ["registered": .bool(!unlinked.contains(frame.args["jid"].stringValue))]
            case "setting get": return .string(settings[frame.args["key"].stringValue] ?? "")
            case "disco info": return ["identities": [["category": elsewhere == nil ? "server" : "gateway", "type": .string(elsewhere ?? "im")]]]
            default: return .null
            }
        }
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token, refused.holds("\(frame.module) \(frame.method)") else { answer?(frame); return }
            transport?.fail(token, "remote-server-timeout")
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        if online {
            for owner in [account] + others.keys.sorted() {
                transport.emit("conn", "State", ["acc": .string(owner), "state": "connected"])
            }
        }
        return (model, transport)
    }

    private func titles(_ model: ChatsListViewModel) -> [String] {
        model.folders.map(\.title)
    }

    private func jids(_ model: ChatsListViewModel) -> Set<String> {
        Set(model.chats.values.flatMap { $0 }.map(\.entry.jid))
    }

    func testEachConnectedBridgeWithChatsHasATabBeforeTheOwnFolders() async throws {
        let name = "tabs.example"
        let (model, transport) = try await model(name, rows: [
            row("ann@\(name)", unread: 1), row("7@telegram.\(name)", unread: 2), row("8@telegram.\(name)"),
            row("team@telegram.\(name)?join", unread: 1, fields: ["groupchat": true]), row("9@whatsapp.\(name)"),
            row("1@pigeon.\(name)"), row("2@signal.\(name)")
        ], services: [
            service("whatsapp.\(name)", "whatsapp"), service("telegram.\(name)", "telegram"), service("pigeon.\(name)", "carrier-pigeon", registers: false),
            service("signal.\(name)", "signal"), service("discord.\(name)", "discord")
        ], unlinked: ["signal.\(name)"], folders: #"{"workspaces":[{"id":"a","name":"Family","ts":1,"filter":{"groups":["Family"]}}]}"#)

        await waitUntil { await MainActor.run { model.folders.count == 7 } }
        XCTAssertEqual(titles(model), ["All", "Unread", "Groups", "Telegram", "WhatsApp", "pigeon.\(name)", "Family"], "unlinked Signal and Discord with no chat have none")
        XCTAssertEqual(model.ownFolders.map(\.name), ["Family"], "nothing to edit in a bridge's tab")

        let tab = try XCTUnwrap(model.folders.first { $0.title == "Telegram" })
        XCTAssertEqual(model.unreadCount(of: tab), 2)
        let menu = ChatFolderMenu.entries(model.folders, active: "all", unread: model.unreadCount, onSelect: { _ in }, onEdit: {})
        let counts = menu.compactMap { if case .item(let item) = $0 { item.unread } else { nil } }
        XCTAssertEqual(counts, [0, 3, 1, 2, 0, 0, 0, 0])
        let held = ChatsListScreen(viewModel: model, onNewChat: {}).folderMenu(tab.id)
        XCTAssertEqual(held.count, 1, "only Edit folders…")

        model.selectFolder(tab.id)
        XCTAssertEqual(jids(model), ["7@telegram.\(name)", "8@telegram.\(name)", "team@telegram.\(name)?join"])
        await waitUntil { transport.last("setting", "set")?.args["value"].stringValue == tab.id }
        XCTAssertTrue(transport.calls("sync", "set").isEmpty, "the tabs are this device's alone")
    }

    func testTheTabGoesWithTheBridgeAndWithItsLastChat() async throws {
        let name = "gone.example"
        let (model, transport) = try await model(name, rows: [row("7@telegram.\(name)"), row("9@whatsapp.\(name)")], services: [
            service("telegram.\(name)", "telegram"), service("whatsapp.\(name)", "whatsapp")
        ])
        await waitUntil { await MainActor.run { model.folders.count == 5 } }
        model.selectFolder("bridge.telegram.\(name)")

        let gateway = try XCTUnwrap(GatewayList.shared.gateways(of: BareJID(account)).first { $0.jid == telegram })
        GatewayList.shared.setRegistered(false, for: gateway)
        await waitUntil { await MainActor.run { model.folders.count == 4 } }
        XCTAssertEqual(titles(model).last, "WhatsApp")
        XCTAssertEqual(model.activeFolderID, ChatListFolder.allID)
        XCTAssertEqual(jids(model).count, 2)

        transport.emit("chatlist", "Remove", ["acc": .string(account), "jid": .string("9@\(whatsapp)")])
        await waitUntil { await MainActor.run { model.folders.count == 3 } }
        XCTAssertEqual(titles(model), ["All", "Unread", "Groups"])
    }

    func testTwoBridgesToOneNetworkAreToldApartByTheirDomains() async throws {
        let name = "two.example"
        let (model, _) = try await model(name, rows: [row("7@tg1.\(name)"), row("8@tg2.\(name)"), row("9@whatsapp.\(name)")], services: [
            service("tg2.\(name)", "telegram"), service("tg1.\(name)", "telegram"), service("whatsapp.\(name)", "whatsapp")
        ])
        await waitUntil { await MainActor.run { model.folders.count == 6 } }
        XCTAssertEqual(titles(model).suffix(3), ["Telegram · tg1.\(name)", "Telegram · tg2.\(name)", "WhatsApp"])
    }

    func testAnOwnFolderOfJustTheBridgeStandsForIt() async throws {
        let name = "own.example"
        let folders = #"{"workspaces":[{"id":"a","name":"tg","ts":1,"filter":{"domains":["telegram.own.example"]}},"#
            + #"{"id":"b","name":"WhatsApp","ts":1,"filter":{"domains":["whatsapp.own.example"],"muted":false}}]}"#
        let (model, _) = try await model(name, rows: [row("7@telegram.\(name)"), row("9@whatsapp.\(name)")], services: [
            service("telegram.\(name)", "telegram"), service("whatsapp.\(name)", "whatsapp")
        ], folders: folders)
        await waitUntil { await MainActor.run { model.folders.count == 6 } }
        XCTAssertEqual(titles(model).suffix(3), ["WhatsApp · whatsapp.\(name)", "tg", "WhatsApp"])
    }

    func testABridgeOnAnotherServerIsConnectedOnceAChatGoesThroughIt() async throws {
        let name = "foreign.example"
        let (model, _) = try await model(name, rows: [row("7@tg.elsewhere.example"), row("bob@people.example")], services: [], gatewaysElsewhere: ["tg.elsewhere.example": "telegram"])
        await waitUntil { await MainActor.run { model.folders.count == 4 } }
        XCTAssertEqual(titles(model).last, "Telegram")
    }

    func testTheTabsOfTheLastRunStandBeforeAnythingIsAsked() async throws {
        let name = "kept.example"
        let (model, transport) = try await model(name, rows: [row("7@telegram.\(name)")], services: [service("telegram.\(name)", "telegram")], settings: [
            ChatBridgeTabs.setting: #"{"telegram.kept.example":"telegram"}"#, TackyAPI.activeFolderSetting: "bridge.telegram.kept.example"
        ], online: false)
        XCTAssertEqual(titles(model), ["All", "Unread", "Groups", "Telegram"])
        XCTAssertEqual(model.activeFolderID, "bridge.telegram.\(name)")
        XCTAssertTrue(transport.calls("search", "services").isEmpty)
    }

    func testAnAccountWithNoChatElsewhereAsksNothing() async throws {
        let name = "plain.example"
        let (model, transport) = try await model(name, rows: [row("ann@\(name)")], services: [])
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(titles(model), ["All", "Unread", "Groups"])
        XCTAssertTrue(transport.calls("search", "services").isEmpty)
    }

    func testTheTabHasEveryKindOfChatOfItsGatewayOnEitherAccount() async throws {
        let name = "kinds.example"
        let domain = "telegram.\(name)"
        let (model, _) = try await model(name, rows: telegramChats(domain) + [row("ann@\(name)")], services: [service(domain, "telegram")], gatewaysElsewhere: [domain: "telegram"], others: [
            "me@second.example": [row("bob@second.example"), row("77@\(domain)")]
        ])
        await waitUntil { await MainActor.run { model.folders.count == 4 && model.allChats.count == 2 } }
        model.selectFolder("bridge." + domain)
        let rows: [ChatListItem] = model.allChats.values.flatMap { $0.values }
        let all = Set(rows.filter { ChatsListViewModel.isShown($0.entry, searching: false) }.map(\.entry.jid))
        XCTAssertEqual(jids(model), all.subtracting(["ann@\(name)", "bob@second.example"]))
        XCTAssertTrue(jids(model).isSuperset(of: [domain, "123@\(domain)", "-123@\(domain)?join", "123+e2e-9@\(domain)", "77@\(domain)"]))
    }

    func testAGatewayThatDoesNotTellTheRegistrationHasATabByItsChats() async throws {
        let name = "untold.example"
        let (model, _) = try await model(
            name, rows: [row("7@telegram.\(name)"), row("tg.\(name)")],
            services: [service("telegram.\(name)", "telegram"), service("tg.\(name)", "telegram", registers: false)],
            refused: Refusals(["gateway registration"])
        )
        await waitUntil { await MainActor.run { model.folders.count == 5 } }
        XCTAssertEqual(titles(model).suffix(2), ["Telegram · telegram.\(name)", "Telegram · tg.\(name)"], "not the gateway's own chat alone")
    }

    func testAServerThatDoesNotListItsGatewaysLeavesTheTabToTheGateway() async throws {
        let name = "unlisted.example"
        let (model, _) = try await model(
            name, rows: [row("7@telegram.\(name)")], services: [], gatewaysElsewhere: ["telegram.\(name)": "telegram"], refused: Refusals(["search services"])
        )
        await waitUntil { await MainActor.run { model.folders.count == 4 } }
        XCTAssertEqual(titles(model).last, "Telegram")
    }

    func testAGatewayLearnedLateByARowGetsItsTabThen() async throws {
        let name = "late.example"
        let refused = Refusals(["disco info"])
        let (model, transport) = try await model(
            name, rows: [row("7@tg.late-elsewhere.example")], services: [], gatewaysElsewhere: ["tg.late-elsewhere.example": "telegram"], refused: refused
        )
        await waitUntil { !transport.calls("disco", "info").isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.folders.count, 3)

        refused.clear()
        let api = try model.appEnv.api()
        let mark = await GatewayDomains.shared.network(of: "7@tg.late-elsewhere.example", acc: account, api: api)
        XCTAssertEqual(mark, .telegram)
        await waitUntil { await MainActor.run { model.folders.count == 4 } }
        XCTAssertEqual(titles(model).last, "Telegram")
    }
}
