import Foundation
import XCTest
@testable import AnotherIM

/// `SyncStore`: an account's keys read whole by pages, kept by `sync Changed`, read again at `sync Synced`.
@MainActor
final class SyncStoreTests: XCTestCase {
    private let acc = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    private func changed(_ args: [String: JSONValue]) -> XMPPEvent {
        var all = args
        all["acc"] = .string(acc.rawValue)
        all["ns"] = all["ns"] ?? "shared"
        return XMPPEvent(TackyEvent(module: "sync", name: "Changed", args: .object(all)))
    }

    func testAReadTakesEveryPageAndSkipsTheDeleted() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            guard frame.method == "list" else { return .null }
            if frame.args["after"] != "draft/a@x.org" {
                return ["entries": [["exists": true, "key": "draft/a@x.org", "ns": "shared", "ts": 1, "value": "1"]], "more": true, "last": "draft/a@x.org"]
            }
            return ["entries": [
                ["exists": true, "key": "pins/b@x.org", "ns": "shared", "ts": 2, "value": "2"],
                ["exists": false, "deleted": true, "key": "pins/c@x.org", "ns": "shared"]
            ], "more": false, "last": "pins/c@x.org"]
        }
        let store = SyncStore(runtime: nil, api: TackyAPI(backend: backend))
        await store.load(acc)
        XCTAssertTrue(store.isLoaded(acc))
        XCTAssertEqual(store.value(acc, "draft/a@x.org"), SyncValue(value: "1", stamp: 1))
        XCTAssertEqual(store.value(acc, "pins/b@x.org"), SyncValue(value: "2", stamp: 2))
        XCTAssertNil(store.value(acc, "pins/c@x.org"))
    }

    func testAChangeIsToldUnderItsPrefixAndADeleteTakesTheKeyAway() async throws {
        let store = SyncStore(runtime: nil, api: nil)
        var heard: [SyncStore.Change] = []
        _ = store.listen(prefix: "pins/") { heard.append($0) }
        store.handle(changed(["key": "pins/b@x.org", "value": "[]", "ts": 5, "remote": true]))
        store.handle(changed(["key": "draft/b@x.org", "value": "{}", "ts": 6, "remote": true]))
        store.handle(changed(["key": "pins/b@x.org", "deleted": true, "ts": 7, "remote": true]))
        XCTAssertEqual(heard.map(\.key), ["pins/b@x.org", "pins/b@x.org"])
        XCTAssertEqual(heard.first?.value, SyncValue(value: "[]", stamp: 5))
        XCTAssertNil(heard.last?.value)
        XCTAssertNil(store.value(acc, "pins/b@x.org"))
        XCTAssertEqual(store.value(acc, "draft/b@x.org")?.value, "{}")
    }

    func testAnotherNamespaceIsNotTheAppsKeys() {
        let store = SyncStore(runtime: nil, api: nil)
        store.handle(changed(["key": "pins/b@x.org", "value": "[]", "ns": "other"]))
        XCTAssertNil(store.value(acc, "pins/b@x.org"))
    }

    func testARemovedAccountForgetsItsKeys() {
        let store = SyncStore(runtime: nil, api: nil)
        store.handle(changed(["key": "draft/b@x.org", "value": "{}"]))
        store.handle(XMPPEvent(TackyEvent(module: "account", name: "Removed", args: ["acc": .string(acc.rawValue)])))
        XCTAssertNil(store.value(acc, "draft/b@x.org"))
        XCTAssertFalse(store.isLoaded(acc))
    }

    /// start over or a restore destroys the store: the keys read from it go too
    func testADestroyedStoreForgetsEveryAccountsKeys() {
        let store = SyncStore(runtime: nil, api: nil)
        store.handle(changed(["key": "draft/b@x.org", "value": "{}"]))
        store.handle(XMPPEvent(TackyEvent(module: "storage", name: "Destroyed", args: [:])))
        XCTAssertNil(store.value(acc, "draft/b@x.org"))
        XCTAssertFalse(store.isLoaded(acc))
        XCTAssertTrue(SyncStore.wants(XMPPEvent(TackyEvent(module: "storage", name: "Destroyed", args: [:]))))
    }

    /// a read answered with the old keys after the store or the account went does not bring them back
    func testAReadOutAcrossADestroyOrARemovalDoesNotPutTheOldKeysBack() async throws {
        let gone = [
            XMPPEvent(TackyEvent(module: "storage", name: "Destroyed", args: [:])),
            XMPPEvent(TackyEvent(module: "account", name: "Removed", args: ["acc": .string(acc.rawValue)]))
        ]
        for event in gone {
            let (backend, transport) = try await makeBackend()
            transport.answerRequests { _ in nil }
            let store = SyncStore(runtime: nil, api: TackyAPI(backend: backend))
            let read = Task { await store.load(acc) }
            await waitUntil { transport.last("sync", "list") != nil }
            store.handle(event)
            let token = try XCTUnwrap(transport.last("sync", "list")?.token)
            transport.answer(token, ["entries": [["exists": true, "key": "draft/a@x.org", "ns": "shared", "ts": 1, "value": "1"]], "more": false, "last": "draft/a@x.org"])
            await read.value
            XCTAssertFalse(store.isLoaded(acc))
            XCTAssertNil(store.value(acc, "draft/a@x.org"))
        }
    }
}
