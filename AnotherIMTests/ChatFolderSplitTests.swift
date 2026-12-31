import XCTest
@testable import AnotherIM

/// A folder's rows over two accounts: one list, or a section for each once the folder is split.
@MainActor
final class ChatFolderSplitTests: XCTestCase {
    private nonisolated static let ann = "ann@example.org"
    private nonisolated static let bob = "bob@example.org"
    private let work = #"{"workspaces":[{"id":"w","name":"Work","ts":1,"filter":{"types":["people"],"color":"teal","later":{"a":1}},"next":2}]}"#

    private nonisolated static func row(_ jid: String, at activity: Double, pinned: Double = 0, _ more: [String: JSONValue] = [:]) -> JSONValue {
        .object(["jid": .string(jid), "last_activity": .number(activity), "pinned": .number(pinned)].merging(more) { $1 })
    }

    private func model(
        _ lists: [String: [JSONValue]], split: String = "", store: FakeSyncStore = FakeSyncStore()
    ) async throws -> (ChatsListViewModel, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests(store: store) { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": .array(lists.keys.sorted().map(JSONValue.string))
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "blocking list": []
            case "chatlist get": .array(lists[frame.args["acc"].stringValue] ?? [])
            case "nick get": ""
            case "setting get": .string(frame.args["key"].stringValue == ChatsListViewModel.splitFoldersSetting ? split : "")
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return (model, transport)
    }

    private var twoAccounts: [String: [JSONValue]] {
        [
            Self.ann: [Self.row("a1@x.org", at: 50), Self.row("same@x.org", at: 30), Self.row("ap@x.org", at: 1, pinned: 2)],
            Self.bob: [Self.row("b1@x.org", at: 40), Self.row("same@x.org", at: 30), Self.row("bp@x.org", at: 2, pinned: 2), Self.row("bt@x.org", at: 1, pinned: 1)]
        ]
    }

    private let oneList = [
        "bob@example.org|bt@x.org", "bob@example.org|bp@x.org", "ann@example.org|ap@x.org",
        "ann@example.org|a1@x.org", "bob@example.org|b1@x.org", "ann@example.org|same@x.org", "bob@example.org|same@x.org"
    ]
    private let sections = [
        "ann@example.org|ap@x.org", "ann@example.org|a1@x.org", "ann@example.org|same@x.org",
        "bob@example.org|bt@x.org", "bob@example.org|bp@x.org", "bob@example.org|b1@x.org", "bob@example.org|same@x.org"
    ]

    private func folder(_ id: String, _ model: ChatsListViewModel) throws -> ChatListFolder {
        try XCTUnwrap(model.folders.first { $0.id == id })
    }

    private func menu(_ folder: ChatListFolder, _ model: ChatsListViewModel) -> [KitMenuItem] {
        ChatFolderMenu.entries(of: folder, in: model, onSheet: { _ in }, onDelete: { _ in }).compactMap { entry in
            if case .item(let item) = entry { item } else { nil }
        }
    }

    // MARK: - The order

    func testPinsByNumberThenTheNewestThenTheAccount() async throws {
        let (model, _) = try await model(twoAccounts)
        XCTAssertFalse(model.listed.isSplit)
        XCTAssertEqual(model.listed.items.map(\.id), oneList)
        XCTAssertEqual(model.chatsShown(in: ChatListFolder.groupsID).items, [])
        XCTAssertEqual(model.listed.accounts.map(\.rawValue), [Self.ann, Self.bob])
    }

    func testTwoAccountsNotesAreNamedByTheirAccountInOneListAlone() async throws {
        let (model, _) = try await model([Self.ann: [Self.row(Self.ann, at: 3)], Self.bob: [Self.row(Self.bob, at: 2), Self.row("b1@x.org", at: 1)]])
        XCTAssertEqual(model.listed.items.map(\.displayName), [Self.ann, Self.bob, "b1"])
        await model.setSplit(try folder("all", model), true)
        let notes = String(localized: .chatsListSelfNotes)
        XCTAssertEqual(model.listed.items.map(\.displayName), [notes, notes, "b1"])
    }

    func testTheNextChatIsTheNextRowDrawn() async throws {
        let (model, _) = try await model(twoAccounts)
        let from = (owner: try BareJID(Self.ann), chat: "a1@x.org")
        XCTAssertEqual(ChatsListViewModel.step(model.listed.items, from: from, by: 1)?.id, "bob@example.org|b1@x.org")
        await model.setSplit(try folder("all", model), true)
        XCTAssertEqual(ChatsListViewModel.step(model.listed.items, from: from, by: 1)?.id, "ann@example.org|same@x.org")
    }

    func testARoomOnTwoAccountsIsTwoRowsWhereTheirNewestStood() throws {
        func item(_ owner: String, _ jid: String, at activity: Double, room: String = "") throws -> ChatListItem {
            ChatListItem(owner: try BareJID(owner), entry: ChatEntry(Self.row(jid, at: activity, room.isEmpty ? [:] : [
                "groupchat": true, "kind": "muc", "mux_room": .string(room)
            ])))
        }
        let rows = ChatListRows(try [
            item(Self.ann, "dev.team@muc2.example?join", at: 50, room: "team@muc2.example"), item(Self.bob, "carol@x.org", at: 40),
            item(Self.bob, "dev.team@muc2.example?join", at: 30, room: "team@muc2.example"), item(Self.ann, "team@muc2.example?join", at: 20, room: "team@muc2.example")
        ])
        let lines = Muc2Rules.group(rows.items) { owner in
            var source = Muc2Rules.GroupingSource()
            source.name = { _, members in "\(owner.rawValue) \(members.count)" }
            return source
        }
        XCTAssertEqual(lines.map(\.id), ["ann@example.org|muc2|team@muc2.example", "bob@example.org|carol@x.org", "bob@example.org|muc2|team@muc2.example"])
        let names = lines.compactMap { if case .head(let head) = $0 { head.name } else { nil } }
        XCTAssertEqual(names, ["ann@example.org 2", "bob@example.org 1"], "each by its own account's rows")
    }

    // MARK: - The choice

    func testABuiltInFoldersChoiceIsThisDevicesAndItsOwn() async throws {
        let store = FakeSyncStore()
        let (model, transport) = try await model(twoAccounts, store: store)
        let item = try XCTUnwrap(menu(folder("all", model), model).first)
        XCTAssertEqual(item.title, "Split by account")
        XCTAssertFalse(item.isChecked)
        item.action?()
        await waitUntil { await MainActor.run { model.listed.isSplit } }
        XCTAssertEqual(model.listed.items.map(\.id), sections)
        XCTAssertTrue(try XCTUnwrap(menu(folder("all", model), model).first).isChecked)
        XCTAssertFalse(model.chatsShown(in: ChatListFolder.unreadID).isSplit, "the folder beside it keeps its own")
        await waitUntil { transport.calls("setting", "set").contains { $0.args["key"].stringValue == ChatsListViewModel.splitFoldersSetting } }
        XCTAssertEqual(transport.calls("setting", "set").last { $0.args["key"].stringValue == ChatsListViewModel.splitFoldersSetting }?.args["value"].stringValue, #"["all"]"#)
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)

        model.selectFolder(ChatListFolder.unreadID)
        XCTAssertFalse(model.listed.isSplit)
        XCTAssertEqual(model.chatsShown(in: "all").items.map(\.id), sections, "as it will be drawn once swiped to")
    }

    func testTheKeptChoiceIsThereForTheFirstRows() async throws {
        let (model, _) = try await model(twoAccounts, split: #"["all","bridge.gone.example"]"#)
        XCTAssertTrue(model.listed.isSplit)
        await model.setSplit(try folder("all", model), false)
        XCTAssertEqual(model.listed.items.map(\.id), oneList)
        XCTAssertEqual(model.splitFolders, ["bridge.gone.example"])
    }

    func testAnOwnFolderKeepsItInItsRecordAndNothingElseChanges() async throws {
        let store = FakeSyncStore([TackyAPI.workspacesKey: work])
        let (model, transport) = try await model(twoAccounts, store: store)
        transport.emit("sync", "Synced", ["acc": .string(Self.ann)])
        await waitUntil { await MainActor.run { model.ownFolders.count == 1 } }
        await waitUntil { await MainActor.run { (try? model.appEnv.api())?.sync.inStep.isEmpty == false } }
        model.selectFolder("w")
        XCTAssertFalse(model.listed.isSplit)

        await model.setSplit(try folder("w", model), true)
        XCTAssertTrue(model.listed.isSplit)
        let split = try JSONValue.parse(XCTUnwrap(store.value(TackyAPI.workspacesKey)))["workspaces"].arrayValue.first
        XCTAssertEqual(split?["filter"], ["types": ["people"], "color": "teal", "later": ["a": 1], "split_accounts": true])
        XCTAssertEqual(split?["next"], 2)
        XCTAssertEqual(split?["name"], "Work")
        XCTAssertFalse(model.rules(ofFolder: "w").isEmpty)
        XCTAssertTrue(ChatFolderRules(["split_accounts": true]).isEmpty, "no rule of what is shown")

        // the editor writes the filter back whole
        try await model.saveFolder(id: "w", name: "Job", rules: model.rules(ofFolder: "w"))
        XCTAssertTrue(try folder("w", model).isSplit)

        await model.setSplit(try folder("w", model), false)
        XCTAssertFalse(model.listed.isSplit)
        let whole = try JSONValue.parse(XCTUnwrap(store.value(TackyAPI.workspacesKey)))["workspaces"].arrayValue.first
        XCTAssertEqual(whole?["filter"], ["types": ["people"], "color": "teal", "later": ["a": 1]])
        XCTAssertTrue(transport.calls("setting", "set").allSatisfy { $0.args["key"].stringValue != ChatsListViewModel.splitFoldersSetting })
    }

    func testWithOneAccountThereIsNoTick() async throws {
        let (model, _) = try await model([Self.ann: [Self.row("a1@x.org", at: 1)]])
        XCTAssertEqual(menu(try folder("all", model), model).map(\.id), ["folders.edit"])
        XCTAssertEqual(model.listed.items.map(\.id), ["ann@example.org|a1@x.org"])
    }

    func testASearchKeepsTheOpenFoldersWay() async throws {
        let (model, _) = try await model(twoAccounts)
        model.searchString = "same"
        XCTAssertEqual(model.listed.items.map(\.id), ["ann@example.org|same@x.org", "bob@example.org|same@x.org"])
        XCTAssertFalse(model.listed.isSplit)
        await model.setSplit(try folder("all", model), true)
        XCTAssertTrue(model.listed.isSplit)
    }

    // MARK: - Strangers

    func testAStrangersNoticeNamesItsAccountInOneListAndLeavesAlone() async throws {
        let (model, transport) = try await model(twoAccounts)
        let (ann, bob, eve) = try (BareJID(Self.ann), BareJID(Self.bob), BareJID("eve@spam.example"))
        for account in [Self.ann, Self.bob] {
            transport.emit("message", "Blocked", ["acc": .string(account), "from": "eve@spam.example", "reason": "stranger"])
        }
        await waitUntil { await MainActor.run { model.blockedStrangers.rows(ann).count == 1 && model.blockedStrangers.rows(bob).count == 1 } }
        XCTAssertNotEqual(model.blockedStrangers.rows(ann).map(\.id), model.blockedStrangers.rows(bob).map(\.id), "two notices of one list")
        XCTAssertEqual(BlockedStrangers.why(bob), "Messages from strangers to bob@example.org are off")
        model.dismissStranger(eve, owner: bob)
        XCTAssertEqual(model.blockedStrangers.rows(bob), [])
        XCTAssertEqual(model.blockedStrangers.rows(ann).count, 1)
    }
}
