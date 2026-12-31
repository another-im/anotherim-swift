import Foundation
import XCTest
@testable import AnotherIM

/// A room with channels that cannot be read, and an invitation to one.
@MainActor
final class Muc2RoomLoadTests: XCTestCase {
    private let account = "me@example.org"

    private func entry(_ fields: [String: JSONValue]) -> ChatEntry {
        ChatEntry(.object(fields))
    }

    func testARoomThatCannotBeReadIsAskedOnceUntilThereIsAReason() async throws {
        let owner = try BareJID(account)
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "room" { return transport.fail(token, "Not a member") }
            transport.answer(token, .null)
        }
        let store = env.muc2
        let room = "team@muc2.example"
        func drawnUntilUnreadable(asked: Int, _ why: String) async throws {
            for _ in 0 ..< 1000 where !store.isUnreadable(owner, room) {
                XCTAssertNil(store.room(owner, room))
                try await Task.sleep(for: .milliseconds(1))
            }
            for _ in 0 ..< 50 {
                XCTAssertNil(store.room(owner, room))
                await Task.yield()
            }
            XCTAssertTrue(store.isUnreadable(owner, room), why)
            XCTAssertEqual(transport.calls("mux", "room").count, asked, why)
        }

        XCTAssertNil(store.room(owner, room))
        XCTAssertNil(store.room(owner, room))
        XCTAssertFalse(store.isUnreadable(owner, room), "still being asked")
        try await drawnUntilUnreadable(asked: 1, "the first draws")
        store.handle(XMPPEvent(TackyEvent(module: "conn", name: "State", args: ["acc": .string(account), "state": "connected"])))
        try await drawnUntilUnreadable(asked: 2, "a reconnect")
        store.apply(.joined(room: room, nick: "me", occupantID: "o"), owner: owner)
        try await drawnUntilUnreadable(asked: 3, "we are in")
        store.apply(.roomChanged(room: room, gone: false), owner: owner)
        try await drawnUntilUnreadable(asked: 4, "the room moved")
        let invitation = entry(["jid": "dev.team@muc2.example?join", "mux_room": .string(room), "invited": true, "unread": 1])
        store.setRows([invitation], owner: owner)
        try await drawnUntilUnreadable(asked: 5, "we are invited")
        store.setRows([entry(["jid": "dev.team@muc2.example?join", "mux_room": .string(room), "invited": true, "unread": 2])], owner: owner)
        try await drawnUntilUnreadable(asked: 5, "the same invitation")

        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.answer(token, frame.method == "room" ? ["jid": .string(room), "name": "Team", "is_room": true] : .null)
        }
        await store.refreshRoom(owner, room)
        XCTAssertFalse(store.isUnreadable(owner, room))
        XCTAssertEqual(store.room(owner, room)?.name, "Team")
        XCTAssertEqual(transport.calls("mux", "room").count, 6, "Try again")
    }

    func testAnInvitationToARoomsChannelKeepsItsOwnRow() throws {
        let owner = try BareJID(account)
        func item(_ jid: String, invited: Bool) -> ChatListItem {
            ChatListItem(owner: owner, entry: entry([
                "jid": .string("\(jid)?join"), "kind": "muc", "groupchat": true, "mux_room": "team@muc2.example", "invited": .bool(invited)
            ]))
        }
        let rows = [item("dev.team@muc2.example", invited: true), item("team@muc2.example", invited: false)]
        XCTAssertEqual(Muc2Rules.group(rows, owner: owner, source: Muc2Rules.GroupingSource()).map(\.id), [
            "\(account)|dev.team@muc2.example?join",
            "\(account)|muc2|team@muc2.example"
        ])
    }
}
