import Foundation
import XCTest
@testable import AnotherIM

/// Whose stores a folder is written to: those of the accounts it names, every one's when it names none, none's when
/// it names several.
final class ChatFolderScopeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let ann = "ann@one.example"
    private let bob = "bob@two.example"

    private func list(_ text: String) throws -> TackyWorkspaces {
        try XCTUnwrap(TackyWorkspaces(text))
    }

    func testAFolderIsOfTheAccountsItsRulesName() {
        func home(_ filter: JSONValue) -> TackyWorkspaces.Home { TackyWorkspaces.home(of: filter) }
        XCTAssertEqual(home([:]), .everywhere)
        XCTAssertEqual(home(["types": ["groups"], "domains": ["x.example"], "skip_accounts": []]), .everywhere)
        XCTAssertEqual(home(["accounts": ["Ann@one.example"]]), .account(ann))
        XCTAssertEqual(home(["chats": ["c@x"], "chat_accounts": ["c@x": [.string(ann)]]]), .account(ann))
        XCTAssertEqual(home(["exclude": ["c@x"], "exclude_accounts": ["c@x": [.string(ann)]]]), .account(ann))
        XCTAssertEqual(home(["chats": ["c@x"], "picked_on": ["chats": ["c@x": [.string(ann)]]]]), .account(ann))
        XCTAssertEqual(home(["room_categories": [["acc": .string(ann), "room": "r@x", "categories": ["News"]]]]), .account(ann))
        XCTAssertEqual(home(["pins": [["acc": .string(ann), "jid": "c@x"]]]), .account(ann))
        XCTAssertEqual(home(["accounts": [.string(ann)], "chats": ["c@x"], "chat_accounts": ["c@x": [.string(bob)]]]), .device)
        XCTAssertEqual(home(["types": ["people"], "skip_accounts": [.string(bob)]]), .device, "what leaves an account out names it to the others")
    }

    func testAnAccountsValueHoldsNoFolderOfAnother() throws {
        var mine = TackyWorkspaces()
        for (name, filter) in [
            ("Anns", ["accounts": [.string(ann)]]), ("Bobs", ["accounts": [.string(bob)]]), ("Both", ["accounts": [.string(ann), .string(bob)]]), ("Groups", ["types": ["groups"]])
        ] as [(String, JSONValue)] {
            _ = mine.save(id: nil, name: name, filter: filter, now: now)
        }
        let anns = try XCTUnwrap(mine.value(for: ann, over: TackyWorkspaces()))
        XCTAssertEqual(try Set(list(anns).records.map(\.name)), ["Anns", "Groups"])
        XCTAssertFalse(anns.contains(bob))
        XCTAssertFalse(try XCTUnwrap(mine.value(for: bob, over: TackyWorkspaces())).contains(ann))
        XCTAssertNil(try mine.value(for: ann, over: list(anns)), "nothing more to send")
    }

    /// The text is anotherim-js's own shape: `canonWorkspaces` of the union, as its `#push` writes it to every account.
    func testAnotherAccountsFolderThereAlreadyIsNeitherTakenOutNorAnswered() throws {
        let union = #"""
        {"gone":[],"removed":[],"workspaces":[{"filter":{"auto":"default"},"id":"t7505d64a","name":"Chats","ts":1},\#
        {"filter":{"chat_accounts":{"c@tg.example":["ann@one.example"]},"chats":["c@tg.example"],"color":"teal"},"id":"ta","name":"tg","ts":5}]}
        """#
        var mine = try list(union)
        XCTAssertNil(try mine.value(for: bob, over: list(union)))
        XCTAssertNil(try mine.value(for: ann, over: list(union)))

        // changed here, it is told to its own account alone; the other's older copy is no reason to write
        _ = mine.save(id: "ta", name: "Telegram", filter: try XCTUnwrap(mine.records.last?.filter), now: now)
        XCTAssertNil(try mine.value(for: bob, over: list(union)))
        XCTAssertEqual(try list(XCTUnwrap(mine.value(for: ann, over: list(union)))).records.last?.name, "Telegram")

        // anotherim-js writes the whole of it to both again: still no answer
        XCTAssertNil(try mine.value(for: bob, over: list(mine.published)))

        // another folder goes to every account: the foreign one goes along as it stood there
        _ = mine.save(id: nil, name: "Groups", filter: ["types": ["groups"]], now: now)
        let bobs = try list(XCTUnwrap(mine.value(for: bob, over: list(union))))
        XCTAssertEqual(bobs.records.first { $0.id == "ta" }?.name, "tg")
        XCTAssertEqual(bobs.records.count, 3)
    }

    func testAFolderDeletedGoesFromEveryStoreThatHoldsIt() throws {
        let spread = try list(#"{"workspaces":[{"id":"ta","name":"tg","ts":5,"filter":{"accounts":["ann@one.example"]}}]}"#)
        var mine = spread
        mine.remove("ta", now: now)
        for account in [ann, bob] {
            let value = try list(XCTUnwrap(mine.value(for: account, over: spread)))
            XCTAssertTrue(value.records.isEmpty)
            XCTAssertNotNil(value.removed["ta"])
        }
        XCTAssertNil(mine.value(for: bob, over: TackyWorkspaces()))
    }

    func testAFolderThatChangesAccountsLeavesTheStoresItWasIn() throws {
        let filter: JSONValue = ["domains": ["tg.example"], "auto": "default"]
        var mine = TackyWorkspaces()
        _ = mine.save(id: nil, name: "First", filter: ["types": ["bots"]], now: now)
        let id = try XCTUnwrap(mine.save(id: nil, name: "tg", filter: filter, now: now))
        _ = mine.save(id: nil, name: "Last", filter: ["types": ["people"]], now: now)
        let spread = mine

        let new = try XCTUnwrap(mine.save(id: id, name: "tg", filter: ["domains": ["tg.example"], "accounts": [.string(ann)]], now: now))
        XCTAssertNotEqual(new, id)
        XCTAssertEqual(mine.records.map(\.name), ["First", "tg", "Last"], "in its place")
        XCTAssertGreaterThan(try XCTUnwrap(mine.records[1].ts), try XCTUnwrap(mine.removed[id]))
        XCTAssertEqual(try list(XCTUnwrap(mine.value(for: ann, over: spread))).records.map(\.name).sorted(), ["First", "Last", "tg"])
        let bobs = try list(XCTUnwrap(mine.value(for: bob, over: spread)))
        XCTAssertEqual(bobs.records.map(\.name).sorted(), ["First", "Last"])
        XCTAssertNotNil(bobs.removed[id])

        // for every account it stays itself: there is no store to leave
        XCTAssertEqual(mine.save(id: new, name: "tg", filter: filter, now: now), new)
    }

    /// the owner's folder: its chats are one account's, and it is in the other's store since before
    func testASpreadFolderIsBroughtHomeByAddingTheOtherAccountAndTakingItOff() throws {
        let filter: JSONValue = ["chats": ["c@tg.example"], "chat_accounts": ["c@tg.example": [.string(ann)]]]
        var mine = try list(#"{"workspaces":[{"id":"ta","name":"tg","ts":5,"filter":{"chats":["c@tg.example"],"chat_accounts":{"c@tg.example":["ann@one.example"]}}}]}"#)
        let spread = mine
        var rules = ChatFolderRules(filter)
        rules.set(.account(bob), on: .shown, to: true)
        let between = try XCTUnwrap(mine.save(id: "ta", name: "tg", filter: rules.filter, now: now))
        XCTAssertEqual(mine.records.first?.home, .device)
        let bobs = try list(XCTUnwrap(mine.value(for: bob, over: spread)))
        XCTAssertTrue(bobs.records.isEmpty)

        rules.set(.account(bob), on: .shown, to: false)
        _ = mine.save(id: between, name: "tg", filter: rules.filter, now: now)
        XCTAssertEqual(mine.records.first?.home, .account(ann))
        XCTAssertEqual(try list(XCTUnwrap(mine.value(for: ann, over: spread))).records.first?.filter["chats"], ["c@tg.example"])
        XCTAssertNil(mine.value(for: bob, over: bobs))
    }

    func testAFolderOfNoAccountSignedInIsNotShown() throws {
        let all = try list(#"""
        {"workspaces":[{"id":"a","name":"A","ts":1,"filter":{"accounts":["ann@one.example"]}},{"id":"b","name":"B","ts":1,"filter":{"accounts":["bob@two.example"]}},\#
        {"id":"ab","name":"AB","ts":1,"filter":{"accounts":["ann@one.example","bob@two.example"]}},{"id":"n","name":"N","ts":1,"filter":{"types":["bots"]}}]}
        """#)
        XCTAssertEqual(TackyAPI.workspaceTags(all, on: [bob]).map(\.id), ["b", "ab", "n"])
        XCTAssertEqual(TackyAPI.workspaceTags(all, on: []).map(\.id), ["n"])
        XCTAssertEqual(TackyAPI.workspaceTags(all).count, 4, "not known yet who is signed in: nothing is hidden")
    }

    // MARK: - What the editor names

    func testANetworkBringsItsAccountAndTakesItAwayAgain() {
        let telegram = ChatFolderRules.Item.domain("tg.example")
        var rules = ChatFolderRules()
        rules.set(telegram, on: .shown, owners: [ann], to: true)
        XCTAssertEqual(rules.filter, ["domains": ["tg.example"], "accounts": [.string(ann)]])
        rules.set(.group("Family"), on: .shown, owners: [ann], to: true)
        rules.set(telegram, on: .shown, to: false)
        XCTAssertEqual(rules.filter, ["groups": ["Family"], "accounts": [.string(ann)]], "the group needs it still")
        rules.set(.group("Family"), on: .shown, to: false)
        XCTAssertTrue(rules.isEmpty)

        // one the user picked stays
        rules.set(telegram, on: .shown, owners: [ann], to: true)
        rules.set(.account(ann), on: .shown, to: true)
        rules.set(telegram, on: .shown, to: false)
        XCTAssertEqual(rules.filter, ["accounts": [.string(ann)]])

        // left out, it brings nobody
        rules = ChatFolderRules()
        rules.set(telegram, on: .leftOut, owners: [ann], to: true)
        XCTAssertEqual(rules.filter, ["skip_domains": ["tg.example"]])
    }

    func testAChosenChatIsNotLostToTheAccountANetworkBrings() {
        let chat = ChatFolderRules.Item.chat("c@two.example")
        var rules = ChatFolderRules()
        rules.set(chat, on: .shown, account: bob, to: true)
        XCTAssertNil(rules.filter.objectValue["accounts"], "a chat alone names its account itself")
        rules.set(.domain("tg.example"), on: .shown, owners: [ann], to: true)
        XCTAssertEqual(rules.filter["accounts"], [.string(ann), .string(bob)])
        rules.set(.domain("tg.example"), on: .shown, to: false)
        XCTAssertEqual(rules.filter, ["chats": ["c@two.example"], "chat_accounts": ["c@two.example": [.string(bob)]]])
    }
}

/// The same over the wire, two accounts on one device.
@MainActor
final class ChatFolderScopeSyncTests: XCTestCase {
    private let ann = "ann@one.example"
    private let bob = "bob@two.example"

    private func model(_ stores: [String: FakeSyncStore], kept: String = "") async throws -> (ChatsListViewModel, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            if frame.module == "sync" { return stores[frame.args["acc"].stringValue]?.reply(frame) ?? .null }
            return switch "\(frame.module) \(frame.method)" {
            case "account list": .array(stores.keys.sorted().map(JSONValue.string))
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "blocking list", "chatlist get": []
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

    private func comeInStep(_ model: ChatsListViewModel, _ transport: FakeTransport, _ accounts: [String]) async {
        for account in accounts { transport.emit("sync", "Synced", ["acc": .string(account)]) }
        await waitUntil { await MainActor.run { (try? model.appEnv.api())?.sync.inStep.count == accounts.count } }
    }

    private func names(_ store: FakeSyncStore?) -> [String] {
        (store?.value(TackyAPI.workspacesKey).flatMap { TackyWorkspaces($0) }?.records ?? []).map(\.name).sorted()
    }

    private func keptText(_ transport: FakeTransport) -> String? {
        transport.calls("setting", "set").last { $0.args["key"].stringValue == TackyAPI.foldersSetting }?.args["value"].stringValue
    }

    private func rules(_ accounts: [String]) -> ChatFolderRules {
        var rules = ChatFolderRules()
        for account in accounts { rules.set(.account(account), on: .shown, to: true) }
        return rules
    }

    func testEachFolderGoesHome() async throws {
        let stores = [ann: FakeSyncStore(), bob: FakeSyncStore()]
        let (model, transport) = try await model(stores)
        await comeInStep(model, transport, [ann, bob])
        try await model.saveFolder(id: nil, name: "Anns", rules: rules([ann]))
        XCTAssertEqual(names(stores[ann]), ["Anns"])
        XCTAssertNil(stores[bob]?.value(TackyAPI.workspacesKey))

        let before = transport.calls("sync", "set").count
        try await model.saveFolder(id: nil, name: "Both", rules: rules([ann, bob]))
        XCTAssertEqual(transport.calls("sync", "set").count, before, "in no store")
        XCTAssertEqual(model.ownFolders.map(\.name), ["Anns", "Both"])

        var groups = ChatFolderRules()
        groups.set(.kind("groups"), on: .shown, to: true)
        try await model.saveFolder(id: nil, name: "Groups", rules: groups)
        XCTAssertEqual(names(stores[ann]), ["Anns", "Groups"])
        XCTAssertEqual(names(stores[bob]), ["Groups"])

        // the next launch, from this device's copy
        let kept = try XCTUnwrap(keptText(transport))
        let (again, wire) = try await self.model(stores, kept: kept)
        await comeInStep(again, wire, [ann, bob])
        await waitUntil { await MainActor.run { again.ownFolders.map(\.name) == ["Anns", "Both", "Groups"] } }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(wire.calls("sync", "set").isEmpty)
    }

    func testAnAccountSignedInLaterGetsNoFolderOfAnother() async throws {
        let bobs = FakeSyncStore()
        let kept = #"{"workspaces":[{"id":"ta","name":"tg","ts":5,"filter":{"accounts":["ann@one.example"]}},{"id":"tn","name":"Bots","ts":5,"filter":{"types":["bots"]}}]}"#
        let (model, transport) = try await model([ann: FakeSyncStore(), bob: bobs], kept: kept)
        await comeInStep(model, transport, [bob])
        await waitUntil { !transport.calls("sync", "set").isEmpty }
        XCTAssertEqual(names(bobs), ["Bots"])
    }

    func testAFolderAnotherimJSSpreadIsNotAnswered() async throws {
        let union = #"{"gone":[],"removed":[],"workspaces":[{"filter":{"accounts":["ann@one.example"]},"id":"ta","name":"tg","ts":5}]}"#
        let stores = [ann: FakeSyncStore([TackyAPI.workspacesKey: union]), bob: FakeSyncStore()]
        let (model, transport) = try await model(stores, kept: union)
        await comeInStep(model, transport, [ann, bob])
        for stamp in 1 ... 3 {
            transport.emit("sync", "Changed", ["acc": .string(bob), "ns": "shared", "key": "workspaces", "remote": true, "ts": .number(Double(stamp)), "value": .string(union)])
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)
        XCTAssertEqual(model.ownFolders.map(\.name), ["tg"])
    }

    func testAFolderSpreadIsHiddenWhereItsAccountIsNotSignedIn() async throws {
        let store = FakeSyncStore([TackyAPI.workspacesKey: #"{"workspaces":[{"id":"ta","name":"tg","ts":5,"filter":{"accounts":["ann@one.example"]}},{"id":"tn","name":"Bots","ts":5,"filter":{"types":["bots"]}}]}"#])
        let (model, transport) = try await model([bob: store])
        await comeInStep(model, transport, [bob])
        await waitUntil { await MainActor.run { !model.ownFolders.isEmpty } }
        XCTAssertEqual(model.ownFolders.map(\.name), ["Bots"])
    }

    func testAnAccountSignedOutTakesItsFoldersAlongAndRemovesNothing() async throws {
        let stores = [ann: FakeSyncStore(), bob: FakeSyncStore()]
        let (model, transport) = try await model(stores)
        await comeInStep(model, transport, [ann, bob])
        try await model.saveFolder(id: nil, name: "Anns", rules: rules([ann]))
        try await model.saveFolder(id: nil, name: "Both", rules: rules([ann, bob]))
        let sent = transport.calls("sync", "set").count
        transport.emit("account", "Removed", ["acc": .string(ann)])
        await waitUntil { await MainActor.run { model.ownFolders.map(\.name) == ["Both"] } }
        await waitUntil { transport.calls("setting", "set").last { $0.args["key"].stringValue == TackyAPI.foldersSetting }?.args["value"].stringValue.contains("Anns") == false }
        XCTAssertEqual(TackyWorkspaces(try XCTUnwrap(keptText(transport)))?.records.map(\.name), ["Both"])
        XCTAssertEqual(transport.calls("sync", "set").count, sent)
        XCTAssertEqual(names(stores[ann]), ["Anns"], "there for the next sign-in")
    }

    func testAFolderOfOneAccountMadeOffItIsKeptUntilSent() async throws {
        let (model, transport) = try await model([ann: FakeSyncStore(), bob: FakeSyncStore()])
        try await model.saveFolder(id: nil, name: "Anns", rules: rules([ann]))
        transport.emit("account", "Removed", ["acc": .string(ann)])
        await waitUntil { await MainActor.run { model.ownFolders.isEmpty } }
        let sync = try model.appEnv.api().sync
        XCTAssertEqual(sync.folders.records.map(\.name), ["Anns"], "nowhere else yet")
    }

    func testAFolderInFrontStaysThereUnderItsNewID() async throws {
        let (model, transport) = try await model([ann: FakeSyncStore(), bob: FakeSyncStore()])
        await comeInStep(model, transport, [ann, bob])
        try await model.saveFolder(id: nil, name: "Bots", rules: ChatFolderRules(["types": ["bots"]]))
        let id = model.activeFolderID
        try await model.saveFolder(id: id, name: "Bots", rules: ChatFolderRules(["types": ["bots"], "accounts": [.string(ann)]]))
        XCTAssertNotEqual(model.activeFolderID, id)
        XCTAssertEqual(model.activeFolderID, model.ownFolders.first?.id)
    }
}
