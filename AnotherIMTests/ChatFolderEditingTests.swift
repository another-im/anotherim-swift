import Foundation
import XCTest
@testable import AnotherIM

/// The folders as they are written and merged (`TackyWorkspaces`), and what the editor makes of a filter (`ChatFolderRules`).
final class ChatFolderEditingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    // MARK: - The value

    /// both copies and the answer are anotherim-js's own (6d204f729: `mergeWorkspaces`, then `canonWorkspaces`)
    func testTwoCopiesMergeToTheTextAnotherimJSWrites() throws {
        let one = #"""
        {"later":{"a":[1,"é/\"\n"]},"enabled":true,"enabled_ts":5,"removed":[{"id":"told","ts":1789999999999991}],"gone":[{"key":"account ann@example.org","ts":1789999999999992}],\#
        "workspaces":[{"id":"tb","name":"Work","ts":1790000000000000,"filter":{"types":["people"],"domains":["*.work.example"],"next":{"deep":true},"pins":["x"]},"pins_base":{"at":3}},\#
        {"id":"ta","name":"Old name","ts":1789999999999995,"filter":{"chats":["bob@example.org"],"chat_accounts":{"bob@example.org":["ann@example.org"]}}},\#
        {"id":"tauto","name":"Ann","ts":1789999999999991,"filter":{"auto":"account ann@example.org","accounts":["ann@example.org"]}}]}
        """#
        let two = #"""
        {"later":{"a":[2]},"removed":[{"id":"tb","ts":1789999999999999}],"gone":[],"workspaces":[{"id":"told","name":"Told","ts":1789999999999980,"filter":{}},\#
        {"id":"ta","name":"New name","ts":1789999999999998,"filter":{"muted":false}},{"id":"t7505d64a","name":"Chats","ts":1,"filter":{"auto":"default"}},\#
        {"id":"tc","name":"Семья","ts":1789999999999993,"filter":{"groups":["Семья"],"color":"teal","symbol":"◆"}}]}
        """#
        let out = #"""
        {"gone":[{"key":"account ann@example.org","ts":1789999999999992}],"later":{"a":[1,"é/\"\n"]},"removed":[{"id":"told","ts":1789999999999991}],\#
        "workspaces":[{"filter":{"auto":"default"},"id":"t7505d64a","name":"Chats","ts":1},{"filter":{"muted":false},"id":"ta","name":"New name","ts":1789999999999998},\#
        {"filter":{"domains":["*.work.example"],"next":{"deep":true},"pins":["x"],"types":["people"]},"id":"tb","name":"Work","pins_base":{"at":3},"ts":1790000000000000},\#
        {"filter":{"color":"teal","groups":["Семья"],"symbol":"◆"},"id":"tc","name":"Семья","ts":1789999999999993}]}
        """#
        let mine = try XCTUnwrap(TackyWorkspaces(one))
        let theirs = try XCTUnwrap(TackyWorkspaces(two))
        XCTAssertEqual(mine.merged(with: theirs, now: now).published, out)
        XCTAssertEqual(theirs.merged(with: mine, now: now).published, out, "whichever side merges")
        XCTAssertEqual(mine.merged(with: theirs, now: now).records.map(\.id), ["tb", "ta", "t7505d64a", "tc"], "this device's order, the new ones after")
        XCTAssertEqual(TackyWorkspaces(out)?.published, out, "a round trip")
    }

    func testAFolderIsMadeChangedAndDeleted() throws {
        var list = try XCTUnwrap(TackyWorkspaces(#"{"workspaces":[{"id":"w1","name":"Old","ts":5,"filter":{},"pins_base":{"at":1}}],"new":1}"#))
        let id = try XCTUnwrap(list.save(id: nil, name: "Work", filter: ["types": ["people"]], now: now))
        XCTAssertNotNil(id.wholeMatch(of: /t[0-9a-f]{8}/))
        XCTAssertEqual(list.records.map(\.id), ["w1", id])
        XCTAssertEqual(list.records.last?.ts, 1_790_000_000_000_000)

        // a clock behind the list's newest stamp still makes a newer one
        XCTAssertEqual(list.save(id: "w1", name: "New", filter: ["muted": false], now: Date(timeIntervalSince1970: 1)), "w1")
        XCTAssertEqual(list.records.first?.ts, 1_790_000_000_000_001)
        let written = try JSONValue.parse(list.published)
        XCTAssertEqual(written["new"], 1)
        XCTAssertEqual(written["workspaces"].arrayValue.first { $0["id"] == "w1" }?["pins_base"], ["at": 1])

        let before = list
        list.remove(id, now: now)
        XCTAssertEqual(list.records.map(\.id), ["w1"])
        XCTAssertEqual(list.removed[id], 1_790_000_000_000_002)
        XCTAssertEqual(list.value(for: "ann@example.org", over: before), list.published)
        XCTAssertNil(before.value(for: "ann@example.org", over: before))
        XCTAssertEqual(before.merged(with: list, now: now).records.map(\.id), ["w1"], "gone from a copy that still has it")
        XCTAssertNil(list.save(id: id, name: "Work", filter: [:], now: now), "deleted meanwhile")
    }

    func testTheOrderIsThisDevicesAlone() throws {
        var list = try XCTUnwrap(TackyWorkspaces(#"{"workspaces":[{"id":"a","name":"A","ts":1},{"id":"b","name":"B","ts":1},{"id":"c","name":"C","ts":1}]}"#))
        let published = list.published
        list.order(["c", "a"])
        XCTAssertEqual(list.records.map(\.id), ["c", "a", "b"])
        XCTAssertEqual(list.published, published)
        XCTAssertEqual(TackyWorkspaces(list.kept)?.records.map(\.id), ["c", "a", "b"])
    }

    func testAnotherimJSsFirstWindowIsNoFolderUntilItHasARule() throws {
        let plain = try XCTUnwrap(TackyWorkspaces(#"{"workspaces":[{"id":"t7505d64a","name":"Chats","ts":1,"filter":{"auto":"default","color":"teal"}}]}"#))
        XCTAssertTrue(TackyAPI.workspaceTags(plain).isEmpty)
        let ruled = try XCTUnwrap(TackyWorkspaces(#"{"workspaces":[{"id":"t7505d64a","name":"Chats","ts":1,"filter":{"auto":"default","types":["people"]}}]}"#))
        XCTAssertEqual(TackyAPI.workspaceTags(ruled).map(\.name), ["Chats"])
    }

    // MARK: - The rules

    func testWhatTheEditorDoesNotShowStaysAsItCame() {
        let filter: JSONValue = [
            "types": ["people"], "skip_types": ["bots"], "accounts": ["ann@example.org"], "domains": ["*.work.example"], "groups": ["Family"],
            "chats": ["bob@example.org"], "chat_accounts": ["bob@example.org": ["ann@example.org"]], "exclude": ["eve@example.org"],
            "muted": false, "unread": true, "online": true, "color": "teal", "symbol": "◆", "pins": ["x"], "later": ["deep": [1]],
            "room_categories": [["acc": "ann@example.org", "room": "r@mux.example", "categories": ["News"]]]
        ]
        let rules = ChatFolderRules(filter)
        XCTAssertEqual(rules.filter, filter)
        XCTAssertTrue(rules.leavesMuted && rules.leavesRead && rules.leavesOffline)
        XCTAssertFalse(rules.isEmpty)
        XCTAssertTrue(ChatFolderRules(["color": "teal", "auto": "default"]).isEmpty)
    }

    func testAThingIsOnOneSideAtATime() {
        var rules = ChatFolderRules()
        rules.set(.kind("bots"), on: .shown, to: true)
        rules.set(.kind("bots"), on: .leftOut, to: true)
        rules.set(.domain("telegram.example.org"), on: .shown, to: true)
        XCTAssertEqual(rules.filter, ["skip_types": ["bots"], "domains": ["telegram.example.org"]])
        rules.set(.kind("bots"), on: .leftOut, to: false)
        XCTAssertEqual(rules.filter, ["domains": ["telegram.example.org"]])
    }

    func testAChatIsPickedOnTheAccountItsRowIsOn() {
        let bob = ChatFolderRules.Item.chat("bob@example.org")
        var rules = ChatFolderRules()
        rules.set(bob, on: .shown, account: "ann@example.org", to: true)
        rules.set(bob, on: .shown, account: "me@example.org", to: true)
        XCTAssertEqual(rules.filter, ["chats": ["bob@example.org"], "chat_accounts": ["bob@example.org": ["ann@example.org", "me@example.org"]]])
        rules.set(bob, on: .leftOut, account: "ann@example.org", to: true)
        XCTAssertTrue(rules.holds(bob, on: .shown, account: "me@example.org"))
        XCTAssertFalse(rules.holds(bob, on: .shown, account: "ann@example.org"))
        rules.set(bob, on: .shown, to: false)
        XCTAssertEqual(rules.filter, ["exclude": ["bob@example.org"], "exclude_accounts": ["bob@example.org": ["ann@example.org"]]])

        // picked with no account named: on every one, and one more changes nothing
        var everywhere = ChatFolderRules(["chats": ["bob@example.org"]])
        XCTAssertTrue(everywhere.holds(bob, on: .shown, account: "ann@example.org"))
        everywhere.set(bob, on: .shown, account: "ann@example.org", to: true)
        XCTAssertEqual(everywhere.filter, ["chats": ["bob@example.org"]])
    }

    func testAnOlderVersionsFiltersAreSaidAndDropped() {
        var rules = ChatFolderRules(["kind": "muc", "jid": "*@work.example", "muted": true, "types": ["groups"]])
        XCTAssertEqual(rules.older, "jid: *@work.example · kind: muc · muted: true")
        XCTAssertFalse(rules.leavesMuted)
        rules.dropOlder()
        XCTAssertNil(rules.older)
        XCTAssertEqual(rules.filter, ["types": ["groups"]])
    }

    func testADomainAsItIsKept() {
        XCTAssertEqual(ChatFolderRules.domain(" @Company.org "), "company.org")
        XCTAssertEqual(ChatFolderRules.domain("*.company.org"), "*.company.org")
        for typed in ["", "*.", "ann@company.org", "a b", "*", "company.org/x"] {
            XCTAssertNil(ChatFolderRules.domain(typed), typed)
        }
    }
}

/// The folders over the wire: what a device sends, to whom and when.
@MainActor
final class ChatFolderSyncTests: XCTestCase {
    private let account = "me@example.org"

    private func model(_ store: FakeSyncStore, kept: String = "") async throws -> (ChatsListViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests(store: store) { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "blocking list": []
            case "chatlist get": [["jid": "ann@example.org", "last_activity": 5], ["jid": "bob@work.example", "last_activity": 4]]
            case "nick get": ""
            case "setting get": .string(frame.args["key"].stringValue == TackyAPI.foldersSetting ? kept : "")
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return (model, transport)
    }

    private func comeInStep(_ model: ChatsListViewModel, _ transport: FakeTransport) async {
        transport.emit("sync", "Synced", ["acc": .string(account)])
        await waitUntil { await MainActor.run { (try? model.appEnv.api())?.sync.inStep.isEmpty == false } }
    }

    private func written(_ store: FakeSyncStore) -> TackyWorkspaces? {
        store.value(TackyAPI.workspacesKey).flatMap { TackyWorkspaces($0) }
    }

    func testAFolderMadeHereIsSentAndInFront() async throws {
        let store = FakeSyncStore()
        let (model, transport) = try await model(store)
        await comeInStep(model, transport)
        var rules = ChatFolderRules()
        rules.set(.domain("work.example"), on: .shown, to: true)
        try await model.saveFolder(id: nil, name: "Work", rules: rules)

        let folder = try XCTUnwrap(model.ownFolders.first)
        XCTAssertEqual(model.activeFolderID, folder.id)
        XCTAssertEqual(model.chats.values.first?.map(\.entry.jid), ["bob@work.example"])
        XCTAssertEqual(written(store)?.records.first?.filter, ["domains": ["work.example"]])
        XCTAssertEqual(transport.calls("sync", "set").count, 1)

        try await model.saveFolder(id: folder.id, name: "Job", rules: model.rules(ofFolder: folder.id))
        XCTAssertEqual(model.ownFolders.map(\.name), ["Job"])
        XCTAssertEqual(written(store)?.records.first?.name, "Job")

        try await model.deleteFolder(folder.id)
        XCTAssertTrue(model.ownFolders.isEmpty)
        XCTAssertEqual(model.activeFolderID, "all")
        XCTAssertEqual(written(store)?.records.count, 0)
        XCTAssertNotNil(written(store)?.removed[folder.id])
    }

    func testTheChatsTabsMenuHoldsTheStripAndPicksFromIt() async throws {
        let store = FakeSyncStore([TackyAPI.workspacesKey: #"{"workspaces":[{"id":"w","name":"Work","ts":1,"filter":{"domains":["work.example"]}},{"id":"t7505d64a","name":"Chats","ts":1,"filter":{"auto":"default"}}]}"#])
        let (model, transport) = try await model(store)
        await comeInStep(model, transport)
        await waitUntil { await MainActor.run { model.ownFolders.count == 1 } }
        model.isSearchOpen = true
        model.searchString = "ann"
        var edits = 0
        func items() -> [KitMenuItem] {
            ChatFolderMenu.entries(model.folders, active: model.activeFolderID, unread: model.unreadCount, onSelect: model.openFolder, onEdit: { edits += 1 }).compactMap { entry in
                if case .item(let item) = entry { item } else { nil }
            }
        }
        XCTAssertEqual(items().map(\.title), ["All", "Unread", "Groups", "Work", "Edit folders…"])
        XCTAssertEqual(items().filter(\.isChecked).map(\.title), ["All"])
        items()[3].action?()
        XCTAssertEqual(items().filter(\.isChecked).map(\.title), ["Work"])
        XCTAssertFalse(model.isSearchOpen)
        XCTAssertEqual(model.chats.values.first?.map(\.entry.jid), ["bob@work.example"])
        items()[4].action?()
        XCTAssertEqual(edits, 1)
        XCTAssertEqual(model.activeFolderID, "w")
    }

    func testAnOrderIsKeptHereAndNotSent() async throws {
        let store = FakeSyncStore([TackyAPI.workspacesKey: #"{"workspaces":[{"id":"a","name":"A","ts":1,"filter":{}},{"id":"b","name":"B","ts":1,"filter":{}}]}"#])
        let (model, transport) = try await model(store)
        await comeInStep(model, transport)
        await waitUntil { await MainActor.run { model.ownFolders.count == 2 } }
        XCTAssertNil(transport.calls("setting", "set").last { $0.args["key"].stringValue == TackyAPI.foldersSetting }, "a device that only reads keeps nothing")
        try await model.orderFolders(["b", "a"])
        await waitUntil { await MainActor.run { model.ownFolders.map(\.id) == ["b", "a"] } }
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)
        let kept = try XCTUnwrap(transport.calls("setting", "set").last { $0.args["key"].stringValue == TackyAPI.foldersSetting })
        XCTAssertEqual(TackyWorkspaces(kept.args["value"].stringValue)?.records.map(\.id), ["b", "a"])
    }

    func testNothingIsSentBeforeTheAccountIsInStep() async throws {
        let store = FakeSyncStore([TackyAPI.workspacesKey: #"{"workspaces":[{"id":"theirs","name":"Theirs","ts":9,"filter":{}}]}"#])
        let (model, transport) = try await model(store)
        try await model.saveFolder(id: nil, name: "Mine", rules: ChatFolderRules())
        XCTAssertEqual(model.ownFolders.map(\.name).last, "Mine")
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)
        await comeInStep(model, transport)
        await waitUntil { !transport.calls("sync", "set").isEmpty }
        XCTAssertEqual(Set(written(store)?.records.map(\.name) ?? []), ["Mine", "Theirs"])
    }

    func testAFolderAnotherDevicesWriteLostIsSentAgain() async throws {
        let store = FakeSyncStore()
        let (model, transport) = try await model(store)
        await comeInStep(model, transport)
        try await model.saveFolder(id: nil, name: "Mine", rules: ChatFolderRules())
        let sent = transport.calls("sync", "set").count
        transport.emit("sync", "Changed", [
            "acc": .string(account), "ns": "shared", "key": "workspaces", "remote": true, "ts": 99,
            "value": #"{"workspaces":[{"id":"theirs","name":"Theirs","ts":9,"filter":{}}],"removed":[],"gone":[]}"#
        ])
        await waitUntil { transport.calls("sync", "set").count > sent }
        XCTAssertEqual(Set(written(store)?.records.map(\.name) ?? []), ["Mine", "Theirs"])
        await waitUntil { await MainActor.run { model.ownFolders.map(\.name) == ["Mine", "Theirs"] } }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(transport.calls("sync", "set").count, sent + 1, "sent once, not back and forth")
    }

    func testFoldersTooLongForTheStoreAreRefusedAndNothingChanges() async throws {
        let (model, transport) = try await model(FakeSyncStore())
        await comeInStep(model, transport)
        var rules = ChatFolderRules()
        for index in 0 ..< 700 { rules.set(.chat("somebody-with-a-long-name-\(index)@example.org"), on: .shown, to: true) }
        do {
            try await model.saveFolder(id: nil, name: "Big", rules: rules)
            XCTFail("kept")
        } catch {}
        XCTAssertTrue(model.ownFolders.isEmpty)
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)
    }
}

/// The networks and the domains the editor offers by name.
@MainActor
final class ChatFolderNetworksTests: XCTestCase {
    private let account = "me@folders.example"

    private func gateway(_ jid: String, _ type: String, registers: Bool = true, registered: Bool? = nil) throws -> GatewayEntry {
        let service = TackyService([
            "jid": .string(jid), "identities": [["category": "gateway", "type": .string(type)]],
            "features": registers ? ["jabber:iq:register"] : []
        ])
        var entry = try XCTUnwrap(GatewayEntry(account: BareJID(account), service: service))
        entry.registered = registered
        return entry
    }

    private func networks(_ jids: [String], gateways: [GatewayEntry]) throws -> ChatFolderNetworks {
        let owner = try BareJID(account)
        let chats = jids.map { ChatListItem(owner: owner, entry: ChatEntry(["jid": .string($0)])) }
        return ChatFolderNetworks(chats: [owner: chats]).adding(gateways)
    }

    func testTheConnectedNetworksAreListedWithNoChatNeeded() throws {
        let networks = try networks(["ann@people.example"], gateways: [
            gateway("wa.folders.example", "whatsapp", registered: true),
            gateway("tg2.folders.example", "telegram", registered: true),
            gateway("tg1.folders.example", "telegram", registered: true),
            gateway("a.folders.example", "carrier-pigeon", registered: true),
            gateway("sms.folders.example", "sms", registers: false),
            gateway("signal.folders.example", "signal", registered: false),
            gateway("discord.folders.example", "discord")
        ])
        var rules = ChatFolderRules()
        let listed = networks.listed(with: rules, on: .shown)
        XCTAssertEqual(listed.map(networks.title), ["Telegram", "Telegram", "Telephone", "WhatsApp", "a.folders.example"])
        XCTAssertEqual(listed.map(networks.line), ["tg1.folders.example", "tg2.folders.example", "sms.folders.example", "wa.folders.example", "Bridge"])

        // picked, it is the domain a hand would type; one unlinked since is still named
        rules.set(.domain(listed[0]), on: .shown, to: true)
        XCTAssertEqual(rules.filter, ["domains": ["tg1.folders.example"]])
        rules.set(.domain("signal.folders.example"), on: .leftOut, to: true)
        XCTAssertTrue(networks.listed(with: rules, on: .leftOut).contains("signal.folders.example"))
        XCTAssertFalse(networks.listed(with: rules, on: .shown).contains("signal.folders.example"))
    }

    func testOneGatewayOnTwoAccountsIsOneRow() throws {
        let entry = try gateway("tg.folders.example", "telegram", registered: true)
        XCTAssertEqual(try networks([], gateways: [entry, entry]).listed(with: ChatFolderRules(), on: .shown), ["tg.folders.example"])
    }

    func testAGatewayMetInAChatIsConnected() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "search services": []
            case "disco info": ["identities": [["category": "gateway", "type": "telegram"]]]
            default: .null
            }
        }
        let api = TackyAPI(backend: backend)
        let known = await GatewayDomains.shared.network(of: "7@met.folders.example", acc: account, api: api)
        XCTAssertEqual(known, .telegram)
        XCTAssertEqual(try networks(["7@met.folders.example?join"], gateways: []).listed(with: ChatFolderRules(), on: .shown), ["met.folders.example"])
    }

    func testADomainIsOfTheAccountsItIsMetOn() throws {
        let networks = try networks(["ann@people.example", "bob@work.people.example"], gateways: [
            gateway("tg.folders.example", "telegram", registered: true), gateway("signal.folders.example", "signal", registered: false)
        ])
        for domain in ["people.example", "*.people.example", "tg.folders.example", "folders.example"] {
            XCTAssertEqual(networks.accounts(on: domain), [account], domain)
        }
        XCTAssertEqual(networks.accounts(on: "signal.folders.example"), [], "not linked")
        XCTAssertEqual(networks.accounts(on: "nowhere.example"), [])
    }

    func testATypedDomainIsCompletedFromThoseThatExist() throws {
        let networks = try networks(["ann@people.example", "bob@work.people.example", "room@conference.work.example?join"], gateways: [
            gateway("tg.folders.example", "telegram", registered: true), gateway("signal.folders.example", "signal", registered: false)
        ])
        XCTAssertEqual(networks.completions(""), [])
        XCTAssertEqual(networks.completions(" @People"), ["people.example", "work.people.example"])
        XCTAssertEqual(networks.completions("work"), ["work.people.example", "conference.work.example"])
        XCTAssertEqual(networks.completions("tele"), ["tg.folders.example"])
        XCTAssertEqual(networks.completions("signal"), [], "not linked")
        XCTAssertEqual(networks.completions("example", limit: 2).count, 2)
    }
}
