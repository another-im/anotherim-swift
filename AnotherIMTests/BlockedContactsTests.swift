import Foundation
import XCTest
@testable import AnotherIM

/// Blocked contacts (BlockingStore): the block list as it stands, a room's nick on it too, and the people hidden in
/// rooms, each unblocked by exactly what lists them.
@MainActor
final class BlockedContactsTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let key = "hide/den@rooms.example.org/occ:o1"

    private func store(blocks: Bool = true, list: [String]) async throws -> (BlockingStore, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        let entry = JSONValue.object(["key": .string(key), "value": .string(ChatHiddenSenders.value(nick: "Bob")), "ns": "shared", "exists": true, "ts": 1])
        let blocked = JSONValue.array(list.map(JSONValue.string))
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "blocking supported": return .bool(blocks)
            case "blocking list": return blocked
            case "sync list": return ["entries": [entry], "more": false]
            case "sync delete": return ["key": frame.args["key"], "ns": "shared", "exists": false, "ts": 5]
            default: return ""
            }
        }
        let store = BlockingStore(runtime: runtime)
        await store.load(account: account)
        return (store, transport)
    }

    func testARoomsNickAndSomeoneHiddenAreListedAndUnblockedByWhatListsThem() async throws {
        let (store, transport) = try await store(list: ["ann@example.org", "den@rooms.example.org/Zoe"])
        let entries = store.entries(account: account)
        XCTAssertEqual(entries.map(\.title), ["ann@example.org", "den@rooms.example.org/Bob", "den@rooms.example.org/Zoe"])

        await store.unblock(entries[2], account: account)
        XCTAssertEqual(transport.last("blocking", "unblock")?.args["jid"], ["den@rooms.example.org/Zoe"])
        XCTAssertNil(transport.last("sync", "delete"))

        await store.unblock(entries[1], account: account)
        XCTAssertEqual(transport.last("sync", "delete")?.args["key"], .string(key))
        XCTAssertEqual(store.entries(account: account).map(\.title), ["ann@example.org", "den@rooms.example.org/Zoe"])
    }

    func testUnblockAllTakesTheHiddenToo() async throws {
        let (store, transport) = try await store(list: ["den@rooms.example.org/Zoe"])
        await store.unblockAll(account: account)
        XCTAssertNotNil(transport.last("blocking", "unblock_all"))
        XCTAssertEqual(transport.last("sync", "delete")?.args["key"], .string(key))
    }

    func testTheHiddenAreListedWhereTheServerDoesNotBlock() async throws {
        let (store, transport) = try await store(blocks: false, list: [])
        XCTAssertEqual(store.entries(account: account).map(\.title), ["den@rooms.example.org/Bob"])
        await store.unblockAll(account: account)
        XCTAssertNil(transport.last("blocking", "unblock_all"))
        XCTAssertTrue(store.entries(account: account).isEmpty)
    }

    func testAnEntryIsComparedWithItsNickAsItIs() {
        XCTAssertEqual(BlockedEntry.folded("Ann@Example.org"), "ann@example.org")
        XCTAssertEqual(BlockedEntry.folded("Den@Rooms.example.org/Bob"), "den@rooms.example.org/Bob")
    }
}
