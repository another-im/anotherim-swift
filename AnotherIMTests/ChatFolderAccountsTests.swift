import Foundation
import XCTest
@testable import AnotherIM

/// A device with accounts, each with a store of its own.
@MainActor
class ChatFolderAccountsCase: XCTestCase {
    let ann = "ann@one.example"
    let bob = "bob@two.example"

    /// a device: its settings outlive a launch, its accounts come and go
    final class Device: @unchecked Sendable {
        private let lock = NSLock()
        private var settings: [String: String]
        private var accounts: [String]
        private let stores: [String: FakeSyncStore]

        init(_ stores: [String: FakeSyncStore], accounts: [String], settings: [String: String]) {
            self.stores = stores
            self.accounts = accounts
            self.settings = settings
        }

        func setting(_ key: String) -> String {
            lock.withLock { settings[key] ?? "" }
        }

        /// the notifies too, which `answerRequests` leaves out: a setting is written by one
        func serve(_ transport: FakeTransport) {
            transport.onSend = { [weak transport] frame in
                let reply = self.answer(frame)
                if let token = frame.token, let reply { transport?.answer(token, reply) }
            }
        }

        private func answer(_ frame: FakeTransport.SentFrame) -> JSONValue? {
            let acc = frame.args["acc"].stringValue
            if frame.module == "sync" { return stores[acc]?.reply(frame) ?? .null }
            return lock.withLock {
                switch "\(frame.module) \(frame.method)" {
                case "account list": return .array(accounts.map(JSONValue.string))
                case "account exists": return .bool(accounts.contains(acc))
                case "account get": return ["jid": .string(acc), "enabled": true]

                case "blocking list", "chatlist get": return []
                case "nick get": return ""
                case "setting get": return .string(settings[frame.args["key"].stringValue] ?? "")

                case "setting set":
                    settings[frame.args["key"].stringValue] = frame.args["value"].stringValue
                    return .null

                default: return .null
                }
            }
        }
    }

    struct Launch {
        let device: Device
        let env: AppEnvironment
        let model: ChatsListViewModel
        let transport: FakeTransport

        @MainActor var api: TackyAPI { get throws { try env.api() } }
        @MainActor var names: [String] { model.ownFolders.map(\.name) }
    }

    func launch(_ stores: [String: FakeSyncStore], accounts: [String]? = nil, settings: [String: String] = [:]) async throws -> Launch {
        let device = Device(stores, accounts: accounts ?? stores.keys.sorted(), settings: settings)
        let transport = FakeTransport()
        device.serve(transport)
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return Launch(device: device, env: env, model: model, transport: transport)
    }

    func comeInStep(_ launch: Launch, _ accounts: String...) async throws {
        let sync = try launch.api.sync
        for account in accounts {
            launch.transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
            await waitUntil { sync.isLoaded(account) }
            launch.transport.emit("sync", "Synced", ["acc": .string(account)])
        }
        await waitUntil { Set(accounts).isSubset(of: sync.inStep) }
    }

    func text(_ names: String..., removed: String = "") -> String {
        text(names, removed: removed)
    }

    private func text(_ names: [String], removed: String) -> String {
        let records = names.map { #"{"id":"id-\#($0)","name":"\#($0)","ts":5,"filter":{"types":["bots"]}}"# }.joined(separator: ",")
        return #"{"workspaces":[\#(records)],"removed":[\#(removed)]}"#
    }

    func store(_ names: String..., removed: String = "") -> FakeSyncStore {
        FakeSyncStore([TackyAPI.workspacesKey: text(names, removed: removed)])
    }

    func waitFor(_ store: FakeSyncStore?, _ names: [String]) async {
        await waitUntil { Self.names(store) == names }
        XCTAssertEqual(Self.names(store), names)
    }

    func names(_ store: FakeSyncStore?) -> [String] {
        Self.names(store)
    }

    private nonisolated static func names(_ store: FakeSyncStore?) -> [String] {
        (store?.value(TackyAPI.workspacesKey).flatMap { TackyWorkspaces($0) }?.records ?? []).map(\.name).sorted()
    }

    func writes(_ launch: Launch, to account: String) -> Int {
        launch.transport.calls("sync", "set").count { $0.args["acc"].stringValue == account }
    }

    func settle() async throws {
        try await Task.sleep(for: .milliseconds(200))
    }

    let bots = ChatFolderRules(["types": ["bots"]])
}

/// Whose folders are one list with this device's: every account's, but those the user keeps apart.
@MainActor
final class ChatFolderAccountsTests: ChatFolderAccountsCase {
    // MARK: - The switch

    func testEveryAccountSyncsTheFoldersFromTheStart() async throws {
        let stores = [ann: FakeSyncStore(), bob: FakeSyncStore()]
        let here = try await launch(stores)
        try await comeInStep(here, ann, bob)
        try await here.model.saveFolder(id: nil, name: "Anns", rules: ChatFolderRules(["accounts": [.string(ann)]]))
        XCTAssertEqual(stores.values.map(names), [["Anns"], ["Anns"]], "whatever the rules name")
        XCTAssertNil(try here.api.sync.foldersApart(ann))
    }

    func testAnAccountKeptApartIsNeitherWrittenNorRead() async throws {
        let stores = [ann: FakeSyncStore(), bob: store("Bobs")]
        let settings = [TackyAPI.foldersApartSetting: #"{"bob@two.example":"off"}"#]
        let here = try await launch(stores, settings: settings)
        try await comeInStep(here, ann, bob)
        try await here.model.saveFolder(id: nil, name: "Mine", rules: bots)
        here.transport.emit("sync", "Changed", [
            "acc": .string(bob), "ns": "shared", "key": "workspaces", "remote": true, "ts": 99,
            "value": #"{"workspaces":[{"id":"id-new","name":"New","ts":9,"filter":{}}],"removed":[{"id":"id-Mine","ts":9e15}]}"#
        ])
        try await settle()
        XCTAssertEqual(here.names, ["Mine"])
        XCTAssertEqual(names(stores[ann]), ["Mine"])
        XCTAssertEqual(writes(here, to: bob), 0)
        XCTAssertFalse(here.device.setting(TackyAPI.foldersSetting).contains("New"))
    }

    func testAnAccountsChangeBeforeTheChoicesAreReadShowsNothingOfOneKeptApart() async throws {
        let stores = [bob: store("Bobs")]
        let device = Device(stores, accounts: [bob], settings: [TackyAPI.foldersApartSetting: #"{"bob@two.example":"off"}"#])
        let transport = FakeTransport()
        device.serve(transport)
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        let events = await runtime.events()
        try await runtime.start()
        transport.emit("sync", "Changed", [
            "acc": .string(bob), "ns": "shared", "key": "workspaces", "remote": true, "ts": 1, "value": .string(text("Bobs"))
        ])
        for await event in events {
            guard case .tagsChanged(let changed) = event.kind else { continue }
            XCTAssertEqual(changed.tags.filter { !$0.builtin }.map(\.name), [])
            break
        }
    }

    func testTheSwitchParts() async throws {
        let stores = [ann: FakeSyncStore(), bob: FakeSyncStore()]
        let here = try await launch(stores)
        try await comeInStep(here, ann, bob)
        try await here.model.saveFolder(id: nil, name: "Both", rules: bots)
        let bobAccount = try BareJID(bob)
        try await here.env.xmppRuntime().setFoldersSync(bobAccount, on: false)
        await waitUntil { here.device.setting(TackyAPI.foldersApartSetting).contains("off") }
        try await here.model.saveFolder(id: nil, name: "Later", rules: bots)
        XCTAssertEqual(here.names, ["Both", "Later"], "what is here stays")
        XCTAssertEqual(names(stores[ann]), ["Both", "Later"])
        XCTAssertEqual(names(stores[bob]), ["Both"], "what is there stays")

        // a deletion does not go there either
        let id = try XCTUnwrap(here.model.ownFolders.first?.id)
        try await here.model.deleteFolder(id)
        XCTAssertEqual(names(stores[bob]), ["Both"])

        // the next launch
        let next = try await launch(stores, settings: [
            TackyAPI.foldersSetting: here.device.setting(TackyAPI.foldersSetting), TackyAPI.foldersApartSetting: here.device.setting(TackyAPI.foldersApartSetting)
        ])
        try await comeInStep(next, ann, bob)
        try await settle()
        XCTAssertEqual(next.names, ["Later"])
        XCTAssertTrue(next.transport.calls("sync", "set").isEmpty)

        // on again, one list: the deletion made meanwhile holds there too
        try await next.env.xmppRuntime().setFoldersSync(bobAccount, on: true)
        await waitFor(stores[bob], ["Later"])
        XCTAssertFalse(next.device.setting(TackyAPI.foldersApartSetting).contains(bob))
    }

    func testAnAccountThatWentIsNoLongerKeptApart() async throws {
        let stores = [ann: store("Mine"), bob: FakeSyncStore()]
        let here = try await launch(stores, settings: [TackyAPI.foldersApartSetting: #"{"bob@two.example":"off"}"#])
        try await comeInStep(here, ann, bob)
        here.transport.emit("account", "Removed", ["acc": .string(bob)])
        await waitUntil { here.device.setting(TackyAPI.foldersApartSetting) == "{}" }
        XCTAssertNil(try here.api.sync.foldersApart(bob))
    }
}

/// Why nothing takes a folder out of one account's store alone.
@MainActor
final class ChatFolderLeavingTests: ChatFolderAccountsCase {
    // MARK: - Why an account's folders are not taken out of its store

    /// A removal written to one account's store reaches the other's through any device that syncs both: today's merge has
    /// no word for "not in this account".
    func testARemovalInOneStoreDeletesInTheOther() async throws {
        let stores = [ann: store("tg"), bob: store(removed: #"{"id":"id-tg","ts":9}"#)]
        let both = try await launch(stores, settings: [TackyAPI.foldersSetting: text("tg")])
        try await comeInStep(both, ann, bob)
        await waitFor(stores[ann], [])
    }

    /// Nor does taking it out without one: a device with a copy of its own puts it back.
    func testAFolderTakenOutWithNoRemovalComesBack() async throws {
        let stores = [bob: FakeSyncStore()]
        let other = try await launch(stores, settings: [TackyAPI.foldersSetting: text("tg")])
        try await comeInStep(other, bob)
        await waitFor(stores[bob], ["tg"])
    }

    /// The way out that holds: every device with both accounts keeps this one apart, then a device of this one alone deletes it.
    func testDeletedOnADeviceOfThatAccountAloneItStaysWhereItIsKeptApart() async throws {
        let stores = [ann: store("tg"), bob: store("tg")]
        let single = try await launch(stores.filter { $0.key == bob })
        try await comeInStep(single, bob)
        await waitUntil { await MainActor.run { single.names == ["tg"] } }
        try await single.model.deleteFolder("id-tg")
        XCTAssertEqual(names(stores[bob]), [])

        let both = try await launch(stores, settings: [
            TackyAPI.foldersSetting: text("tg"), TackyAPI.foldersApartSetting: #"{"bob@two.example":"off"}"#
        ])
        try await comeInStep(both, ann, bob)
        try await settle()
        XCTAssertEqual(both.names, ["tg"])
        XCTAssertEqual(names(stores[ann]), ["tg"])
        XCTAssertEqual(names(stores[bob]), [])
    }
}
