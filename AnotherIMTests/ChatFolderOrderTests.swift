import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// The strip in the user's order: every folder in any place, kept on this device.
@MainActor
final class ChatFolderOrderTests: XCTestCase {
    private let account = "me@example.org"
    private let workspaces = #"{"workspaces":[{"id":"a","name":"A","ts":1,"filter":{}},{"id":"b","name":"B","ts":1,"filter":{}}]}"#
    private let bridge = "bridge.telegram.example.org"

    private func model(order: String = "", own: String = "", active: String = "", watch: (ChatsListViewModel) -> Void = { _ in }) async throws -> (ChatsListViewModel, FakeTransport) {
        let account = account
        let settings = [
            ChatsListViewModel.folderOrderSetting: order, TackyAPI.foldersSetting: own, TackyAPI.activeFolderSetting: active,
            ChatBridgeTabs.setting: #"{"telegram.example.org":"telegram"}"#
        ]
        let transport = FakeTransport()
        transport.answerRequests(store: FakeSyncStore([TackyAPI.workspacesKey: workspaces])) { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "blocking list": []
            case "chatlist get": [["jid": "ann@example.org", "last_activity": 5], ["jid": "7@telegram.example.org", "last_activity": 4]]
            case "nick get": ""
            case "setting get": .string(settings[frame.args["key"].stringValue] ?? "")
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        watch(model)
        await model.activate()
        transport.emit("sync", "Synced", ["acc": .string(account)])
        await waitUntil { await MainActor.run { model.folders.count == 6 } }
        return (model, transport)
    }

    private func ids(_ model: ChatsListViewModel) -> [String] {
        model.folders.map(\.id)
    }

    func testNamedFoldersFirstNewOnesLastGoneOnesDropped() {
        let folders = ["all", "unread", "a", "b"].map { ChatListFolder(id: $0, name: $0, builtin: false) }
        func ordered(_ ids: [String]) -> [String] { ChatListFolder.ordered(folders, by: ids).map(\.id) }
        XCTAssertEqual(ordered([]), ["all", "unread", "a", "b"])
        XCTAssertEqual(ordered(["b", "all", "unread", "a"]), ["b", "all", "unread", "a"])
        XCTAssertEqual(ordered(["b", "gone", "unread"]), ["b", "unread", "all", "a"])
        XCTAssertEqual(ordered(["b", "b", "a", "b"]), ["b", "a", "all", "unread"])
    }

    func testTheStripStaysAsItWasUntilOneIsMoved() async throws {
        let kept = #"{"workspaces":[{"id":"b","name":"B","ts":1,"filter":{}},{"id":"a","name":"A","ts":1,"filter":{}}]}"#
        let (model, transport) = try await model(own: kept)
        XCTAssertEqual(ids(model), ["all", "unread", "groupchats", bridge, "b", "a"], "the own folders' order of before")
        XCTAssertTrue(transport.calls("setting", "set").allSatisfy { $0.args["key"].stringValue != ChatsListViewModel.folderOrderSetting })
    }

    func testAnyFolderGoesAnywhereAndIsKeptHereAlone() async throws {
        let (model, transport) = try await model()
        let order = ["b", bridge, "all", "a", "groupchats", "unread"]
        model.orderFolders(order)
        XCTAssertEqual(ids(model), order)
        XCTAssertEqual(model.activeFolderID, "all", "the open one stays open")
        await waitUntil { transport.calls("setting", "set").contains { $0.args["key"].stringValue == ChatsListViewModel.folderOrderSetting } }
        let kept = try XCTUnwrap(transport.calls("setting", "set").last { $0.args["key"].stringValue == ChatsListViewModel.folderOrderSetting })
        XCTAssertEqual(try JSONValue.parse(kept.args["value"].stringValue).stringArray, order)
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)
        await model.loadFolders()
        XCTAssertEqual(ids(model), order)
    }

    func testTheKeptOrderIsReadAndTheAppOpensOnTheLastFolderNotTheFirst() async throws {
        let order = #"["b","gone","all","bridge.telegram.example.org","groupchats","unread"]"#
        let (fresh, _) = try await model(order: order)
        XCTAssertEqual(ids(fresh), ["b", "all", bridge, "groupchats", "unread", "a"])
        XCTAssertEqual(fresh.activeFolderID, "all")
        let (returning, _) = try await model(order: order, active: "unread")
        XCTAssertEqual(returning.activeFolderID, "unread")
    }

    func testANewFolderGoesLastAndADeletedOneLeavesAllOpen() async throws {
        let (model, _) = try await model(order: #"["b","a","unread","all","groupchats","bridge.telegram.example.org"]"#)
        try await model.saveFolder(id: nil, name: "New", rules: ChatFolderRules())
        XCTAssertEqual(model.folders.last?.name, "New")
        try await model.deleteFolder(model.activeFolderID)
        XCTAssertEqual(ids(model), ["b", "a", "unread", "all", "groupchats", bridge])
        XCTAssertEqual(model.activeFolderID, "all")
    }

    func testTheStripIsWholeWhenTheFirstRowsLand() async throws {
        let kept = #"{"workspaces":[{"id":"a","name":"A","ts":1,"filter":{}},{"id":"b","name":"B","ts":1,"filter":{}}]}"#
        var seen: [String] = []
        var watching: AnyCancellable?
        _ = try await model(order: #"["b","all"]"#, own: kept, active: "b") { model in
            watching = model.$listed.first { !$0.items.isEmpty }.sink { [weak model] _ in
                seen = [model?.activeFolderID ?? ""] + (model?.folders.map(\.id) ?? [])
            }
        }
        XCTAssertNotNil(watching)
        XCTAssertEqual(seen, ["b", "b", "all", "unread", "groupchats", bridge, "a"])
    }
}
