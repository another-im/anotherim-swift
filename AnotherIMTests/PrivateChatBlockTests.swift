import Foundation
import XCTest
@testable import AnotherIM

/// Block in a room's private chat (PrivateChatBlock): hidden in the room, the real JID and, only where the room
/// names the person by neither, the chat's own address on the block list
@MainActor
final class PrivateChatBlockTests: XCTestCase {
    private let acc = "me@example.org"
    private let room = "den@rooms.example.org"
    private let chat = "den@rooms.example.org/Bob"

    private func makeAPI(occupants: JSONValue, blocked: [String] = [], stored: [String: String] = [:]) async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        let blockedList = JSONValue.array(blocked.map(JSONValue.string))
        let entries = JSONValue.array(stored.map { key, value in
            .object(["key": .string(key), "value": .string(value), "ns": "shared", "exists": true, "ts": 1])
        })
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "occupants"): transport.answer(token, occupants)
            case ("blocking", "list"): transport.answer(token, blockedList)
            case ("sync", "list"): transport.answer(token, ["entries": entries, "more": false])
            case ("sync", "set"): transport.answer(token, ["key": frame.args["key"], "ns": "shared", "exists": true, "ts": 5])
            default: transport.answer(token, "")
            }
        }
        return (TackyAPI(backend: backend), transport)
    }

    private func hidden(_ api: TackyAPI) -> [(key: String, value: TackySyncCache.Value)] {
        api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(room))
    }

    func testBlockHidesThemByTheirOccupantIDAndBlocksTheirRealJID() async throws {
        let (api, transport) = try await makeAPI(occupants: [["nick": "Bob", "occupant_id": "o1", "jid": "Bob@example.org/pc"]])
        try await PrivateChatBlock.block(api: api, acc: acc, chat: chat, lastID: "")
        XCTAssertEqual(transport.last("sync", "set")?.args["key"], "hide/den@rooms.example.org/occ:o1")
        XCTAssertEqual(ChatHiddenSenders.nick(ofValue: transport.last("sync", "set")?.args["value"].stringValue ?? ""), "Bob")
        XCTAssertEqual(transport.last("blocking", "block")?.args["jid"], ["bob@example.org"], "no nick on the list for whoever takes it next")
    }

    func testBlockOfSomeoneTheRoomNamesByNothingElseBlocksTheChatsAddress() async throws {
        let (api, transport) = try await makeAPI(occupants: [["nick": "Bob"]])
        try await PrivateChatBlock.block(api: api, acc: acc, chat: chat, lastID: "")
        XCTAssertNil(transport.last("sync", "set"), "a nick alone is not hidden")
        XCTAssertEqual(transport.last("blocking", "block")?.args["jid"], ["den@rooms.example.org/Bob"])
    }

    func testUnblockTakesAllThreeAwayAndTheNickTheirHidingSaw() async throws {
        let (api, transport) = try await makeAPI(
            occupants: [["nick": "Bob", "occupant_id": "o1", "jid": "bob@example.org/pc"]],
            blocked: ["bob@example.org", "den@rooms.example.org/Bob", "den@rooms.example.org/bobby", "eve@example.org"],
            stored: [
                "hide/den@rooms.example.org/occ:o1": ChatHiddenSenders.value(nick: "bobby"),
                "hide/den@rooms.example.org/occ:o2": ChatHiddenSenders.value(nick: "carl")
            ]
        )
        try await PrivateChatBlock.unblock(api: api, acc: acc, chat: chat, lastID: "")
        XCTAssertEqual(transport.calls("sync", "delete").map { $0.args["key"].stringValue }, ["hide/den@rooms.example.org/occ:o1"])
        let unblocked = Set(transport.last("blocking", "unblock")?.args["jid"].arrayValue.map(\.stringValue) ?? [])
        XCTAssertEqual(unblocked, ["bob@example.org", "den@rooms.example.org/Bob", "den@rooms.example.org/bobby"])
    }

    func testTheChatReadsBlockedByAnyOfTheThree() async throws {
        let (api, _) = try await makeAPI(occupants: [])
        let bob = PrivateChatBlock.person(nick: "Bob", occupant: TackyTypes.Occupant(fromWire: .object(["nick": "Bob", "occupant_id": "o1", "jid": "bob@example.org/pc"])))
        let blocked = { (list: Set<String>) in
            PrivateChatBlock.isBlocked(chat: self.chat, person: bob, blocked: list, hidden: self.hidden(api))
        }
        XCTAssertFalse(blocked([]))
        XCTAssertTrue(blocked(["den@rooms.example.org/Bob"]))
        XCTAssertTrue(blocked(["bob@example.org"]))
        api.sync.take(acc, "hide/den@rooms.example.org/occ:o1", TackySyncCache.Value(value: ChatHiddenSenders.value(nick: "Bob"), ts: 1))
        XCTAssertTrue(blocked([]))
    }

    func testTheBlockFollowsTheirNewNick() async throws {
        let (api, _) = try await makeAPI(occupants: [])
        api.sync.take(acc, "hide/den@rooms.example.org/occ:o1", TackySyncCache.Value(value: ChatHiddenSenders.value(nick: "Bob"), ts: 1))
        let moved = "den@rooms.example.org/Robert"
        let present = PrivateChatBlock.person(nick: "Robert", occupant: TackyTypes.Occupant(fromWire: .object(["nick": "Robert", "occupant_id": "o1"])))
        XCTAssertTrue(PrivateChatBlock.isBlocked(chat: moved, person: present, blocked: [], hidden: hidden(api)), "in the room, by the id")
        let stranger = PrivateChatBlock.person(nick: "Bob", occupant: TackyTypes.Occupant(fromWire: .object(["nick": "Bob", "occupant_id": "o9"])))
        XCTAssertFalse(PrivateChatBlock.isBlocked(chat: chat, person: stranger, blocked: [], hidden: hidden(api)), "whoever takes the nick next")
        let away = PrivateChatBlock.person(nick: "Robert", occupant: nil)
        XCTAssertFalse(PrivateChatBlock.isBlocked(chat: moved, person: away, blocked: [], hidden: hidden(api)))
        api.sync.take(acc, "hide/den@rooms.example.org/occ:o1", TackySyncCache.Value(value: ChatHiddenSenders.value(#"{"nick":"Bob","at":7}"#, nick: "Robert"), ts: 2))
        XCTAssertTrue(PrivateChatBlock.isBlocked(chat: moved, person: away, blocked: [], hidden: hidden(api)), "out of the room, by the nick kept")
        XCTAssertEqual((try? JSONValue.parse(api.sync.value(acc, "hide/den@rooms.example.org/occ:o1")?.value ?? ""))?["at"].int64Value, 7)
    }

    func testAMessageAheadOfItsSendersNewNickIsKnownByItsOccupantID() async throws {
        let hide = "hide/den@rooms.example.org/occ:o1"
        let (api, _) = try await makeAPI(occupants: [["nick": "Robert", "occupant_id": "o1"]])
        api.sync.take(acc, hide, TackySyncCache.Value(value: ChatHiddenSenders.value(nick: "Robert"), ts: 1))
        let byID = await PrivateChatBlock.blocks(api: api, acc: acc, chat: chat, occupantID: "o1", blocked: [])
        XCTAssertTrue(byID, "the notice names the old nick, which nobody holds any more")
        let stranger = await PrivateChatBlock.blocks(api: api, acc: acc, chat: "den@rooms.example.org/Robert", occupantID: "o9", blocked: [])
        XCTAssertFalse(stranger)
    }

    func testAMessageFromABlockedRealJIDIsBlockedWithNothingHidden() async throws {
        let (api, _) = try await makeAPI(occupants: [["nick": "Robert", "occupant_id": "o1", "jid": "rob@example.org/phone"]])
        let blocked = await PrivateChatBlock.blocks(api: api, acc: acc, chat: chat, occupantID: "o1", blocked: ["rob@example.org"])
        XCTAssertTrue(blocked)
    }

    func testSomeoneGoneIsHiddenByTheirLastMessagesOccupantID() async throws {
        let (api, transport) = try await makeAPI(occupants: [])
        try await PrivateChatBlock.block(api: api, acc: acc, chat: chat, lastID: "o1")
        XCTAssertEqual(transport.last("sync", "set")?.args["key"], "hide/den@rooms.example.org/occ:o1")
        XCTAssertNil(transport.last("blocking", "block"))
    }

    func testTheRuntimeMovesTheNickTheirHidingKeepsWithTheChat() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "occupants"): transport.answer(token, [["nick": "Robert", "occupant_id": "o1"]])
            case ("sync", "set"): transport.answer(token, ["key": frame.args["key"], "ns": "shared", "exists": true, "ts": 5])
            default: transport.answer(token, "")
            }
        }
        let api = await runtime.api
        api.sync.take(acc, "hide/den@rooms.example.org/occ:o1", TackySyncCache.Value(value: ChatHiddenSenders.value(nick: "Bob"), ts: 1))
        api.sync.take(acc, "hide/den@rooms.example.org/occ:o2", TackySyncCache.Value(value: ChatHiddenSenders.value(nick: "carl"), ts: 1))
        transport.emit("chatlist", "Moved", ["acc": .string(acc), "from": .string(chat), "to": "den@rooms.example.org/Robert"])
        await waitUntil { transport.last("sync", "set") != nil }
        XCTAssertEqual(transport.calls("sync", "set").map { $0.args["key"].stringValue }, ["hide/den@rooms.example.org/occ:o1"])
        XCTAssertEqual(ChatHiddenSenders.nick(ofValue: transport.last("sync", "set")?.args["value"].stringValue ?? ""), "Robert")
    }

    func testABlockedPrivateChatIsNotTold() async throws {
        let (runtime, transport) = try await makeRuntime()
        let notices = LocalNotices()
        let center = RecordingCenter()
        notices.center = center
        notices.mutes = { AppMuteMirror() }
        notices.blocks = { _, chat, _ in chat == self.chat }
        notices.start(runtime: runtime)
        await settle()
        transport.emit("chatlist", "Item", ["acc": .string(acc), "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        for (index, jid) in [chat, "den@rooms.example.org/Ann"].enumerated() {
            transport.emit("notify", "Notify", [
                "acc": .string(acc), "jid": .string(jid), "body": "hi", "nick": .string(String(jid.split(separator: "/").last ?? "")),
                "unread": 1, "timestamp": .number(Double(index + 1)), "id": .string("m\(index)")
            ])
        }
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.map(\.title), ["Ann · Den"])
        withExtendedLifetime(notices) {}
    }

    private final class RecordingCenter: LocalNoticeCenter {
        var posted: [LocalNotice] = []

        func post(_ notice: LocalNotice) async {
            posted.append(notice)
        }

        func delivered() async -> [AppNoticeFold.Delivered] {
            []
        }

        func remove(_ identifiers: [String]) {}
    }
}
