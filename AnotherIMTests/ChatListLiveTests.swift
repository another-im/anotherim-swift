import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A `chatlist` row as the backend sends it.
private func row(_ jid: String, room: Bool = false, name: String = "") -> JSONValue {
    .object([
        "jid": .string(room ? "\(jid)?join" : jid), "name": .string(name), "groupchat": .bool(room),
        "last_activity": .number(1), "unread": .number(2)
    ])
}

/// `ChatListClient.live`: the frames each action sends, and the list and
/// its changes read from what the backend says.
@MainActor
final class ChatListLiveTests: XCTestCase {
    private let me = "me@example.org"

    private func chat(_ jid: String, room: Bool = false, lastKey: Int64? = nil) -> ChatSummary {
        var chat = ChatSummary(id: ChatID(account: me, jid: jid), title: jid, isRoom: room)
        chat.lastKey = lastKey
        return chat
    }

    func testTheListIsEveryEnabledAccountsRowsWithTheBlockedMarked() async throws {
        let answers = Answers()
        answers.set("chatlist get") { frame in
            frame.args["acc"].stringValue == "me@example.org"
                ? .array([row("alice@example.org", name: "Alice"), row("mallory@example.org")])
                : .array([row("club@conference.example.org", room: true, name: "Club")])
        }
        answers["blocking list"] = .array([.string("Mallory@example.org")])
        let (env, _, _) = try await liveEnvironment(accounts: [me, "work@example.com"], answers)

        let rows = try await ChatListClient.live(env).load()
        XCTAssertEqual(rows.map(\.id.jid), ["alice@example.org", "mallory@example.org", "club@conference.example.org"])
        XCTAssertEqual(rows.map(\.title), ["Alice", "mallory", "Club"], "no name: the local part")
        XCTAssertEqual(rows.map(\.blocked), [false, true, false], "the blocking list, any case")
        XCTAssertEqual(rows.last?.isRoom, true)
    }

    func testEventsBecomeChangesOfTheList() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(ChatListClient.live(env).changes())
        defer { changes.stop() }
        await settle()

        transport.emit("chatlist", "Item", acc: me, ["item": row("bob@example.org", name: "Bob")])
        transport.emit("chatlist", "Remove", acc: me, ["jid": .string("club@conference.example.org?join")])
        transport.emit("chatlist", "Changed", acc: me)
        transport.emit("blocking", "Changed", acc: me, ["list": .array([.string("bob@example.org")])])
        transport.emit("chatlist", "Item", acc: me, ["item": row("bob@example.org", name: "Bob")])
        transport.emit("message", "ChatState", acc: me, ["jid": .string("bob@example.org"), "state": .string("composing")])
        transport.emit("message", "New", acc: me, ["jid": .string("bob@example.org"), "message": .object(["timestamp": .number(5)])])
        transport.emit("message", "New", acc: me, ["jid": .string("bob@example.org"), "message": .object(["timestamp": .number(6), "is_outgoing": .bool(true)])])
        transport.emit("conn", "Features", acc: me)
        await waitUntil { await changes.values.count >= 7 }

        let bob = ChatID(account: me, jid: "bob@example.org")
        let values = changes.values
        guard values.count >= 7 else { return }
        if case .upsert(let row) = values[0] { XCTAssertEqual(row.title, "Bob"); XCTAssertFalse(row.blocked) } else { XCTFail("\(values[0])") }
        XCTAssertEqual(values[1], .remove(ChatID(account: me, jid: "club@conference.example.org")))
        XCTAssertEqual(values[2], .reload(account: me))
        XCTAssertEqual(values[3], .reload(account: me), "a block changes no row of its own")
        if case .upsert(let row) = values[4] { XCTAssertTrue(row.blocked, "the new list marks the row") } else { XCTFail("\(values[4])") }
        XCTAssertEqual(values[5], .chatState(bob, nick: nil, state: "composing"))
        XCTAssertEqual(values[6], .messageFrom(bob, nick: nil))
        XCTAssertEqual(values.count, 7, "our own message and the features change nothing")
    }

    func testTheRowActionsSendTheirFrames() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = ChatListClient.live(env)
        let alice = chat("alice@example.org", lastKey: 42)
        let club = chat("club@conference.example.org", room: true)

        await client.markRead(alice)
        await client.setPinned(alice, true)
        await client.setPinned(alice, false)
        await client.mute(alice, .forever)
        await client.setNotify(club, .all)
        await client.setNotify(alice, .none)
        await client.setNotify(alice, .all)
        await client.close(club)
        await client.leave(club)
        await waitUntil { transport.sentMethods.contains("mucsub subscribed") }

        let sent = transport.sentMethods.filter { !$0.hasPrefix("account ") }
        XCTAssertEqual(Array(sent.prefix(9)), [
            "message mark_own_read", "message mark_displayed", "chatlist pin", "chatlist unpin", "chats mute",
            "notify set", "chats mute", "chats unmute", "chatlist close"
        ])
        XCTAssertEqual(transport.calls("message", "mark_own_read").first?.args["timestamp"].int64Value, 42)
        XCTAssertEqual(transport.calls("chatlist", "close").first?.args["jid"].stringValue, "club@conference.example.org?join", "a room by its wire address")
        XCTAssertEqual(transport.args("bookmarks", "item")["autojoin"].boolValue, false, "leaving takes the bookmark's autojoin off")
        XCTAssertTrue(transport.calls("mucsub", "unsubscribe").isEmpty, "not subscribed: nothing to undo")
    }

    func testAnInvitationIsAcceptedByItsStampOrByJoining() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ChatListClient.live(env)
        try await client.acceptInvitation(chat("club@conference.example.org", room: true, lastKey: 7))
        try await client.acceptInvitation(chat("open@conference.example.org", room: true))
        try await client.declineInvitation(chat("club@conference.example.org", room: true, lastKey: 7))
        try await client.declineInvitation(chat("open@conference.example.org", room: true))
        XCTAssertEqual(transport.args("muc", "accept_invite")["timestamp"].int64Value, 7)
        XCTAssertEqual(transport.args("bookmarks", "item")["autojoin"].boolValue, true)
        XCTAssertEqual(transport.args("muc", "decline_invite")["timestamp"].int64Value, 7)
        XCTAssertEqual(transport.args("chatlist", "close")["jid"].stringValue, "open@conference.example.org?join")

        answers.refuse("muc accept_invite", "item-not-found")
        do {
            try await client.acceptInvitation(chat("club@conference.example.org", room: true, lastKey: 7))
            XCTFail("a refusal throws")
        } catch {}
    }

    func testBlockingAndItsRefusal() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ChatListClient.live(env)
        try await client.setBlocked(chat("spam@example.net"), true)
        try await client.setBlocked(chat("spam@example.net"), false)
        XCTAssertEqual(transport.args("blocking", "block")["jid"], .array([.string("spam@example.net")]))
        XCTAssertEqual(transport.args("blocking", "unblock")["jid"], .array([.string("spam@example.net")]))

        answers.refuse("blocking block", "feature-not-implemented")
        do {
            try await client.setBlocked(chat("spam@example.net"), true)
            XCTFail("a refusal throws")
        } catch {}
    }

    func testTheRosterOfEveryAccountForTheSearch() async throws {
        let answers = Answers()
        answers["roster get"] = .array([.object(["jid": .string("alice@example.org"), "name": .string("Alice")])])
        let (env, _, _) = try await liveEnvironment(answers)
        let hits = await ChatListClient.live(env).roster()
        XCTAssertEqual(hits, [ContactHit(id: ChatID(account: me, jid: "alice@example.org"), name: "Alice")])
    }

    func testAMessageSearchPagesAndDropsTheOneBefore() async throws {
        let answers = Answers()
        answers["message search"] = .object([
            "messages": .array([
                .object(["timestamp": .number(10), "chat_jid": .string("alice@example.org"), "content": .object(["type": .string("text"), "body": .string("the train")])]),
                .object(["timestamp": .number(9), "chat_jid": .string("club@conference.example.org?join"), "content": .object(["type": .string("text"), "body": .string("train?")])])
            ]),
            "last": .number(9), "last_chat_jid": .string("club@conference.example.org?join"), "complete": .bool(false)
        ])
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ChatListClient.live(env)

        let page = try await client.searchMessages(me, "train", nil)
        XCTAssertEqual(page.hits.map(\.chat.jid), ["alice@example.org", "club@conference.example.org"])
        XCTAssertEqual(page.hits.map(\.isRoom), [false, true])
        XCTAssertEqual(page.next?.key, 9)
        XCTAssertEqual(transport.calls("message", "cancel").count, 1, "a new search drops the last")

        _ = try await client.searchMessages(me, "train", page.next)
        XCTAssertEqual(transport.calls("message", "cancel").count, 1, "the next page keeps it")
        XCTAssertEqual(transport.args("message", "search")["before"].int64Value, 9)
        XCTAssertEqual(transport.args("message", "search")["before_chat_jid"].stringValue, "club@conference.example.org?join")

        answers["message search"] = .object(["messages": .array([]), "complete": .bool(true)])
        let last = try await client.searchMessages(me, "train", nil)
        XCTAssertNil(last.next)
    }

    func testTagsAreReadSavedAndRemoved() async throws {
        let answers = Answers()
        answers["tags list"] = .array([
            .object(["id": .string("all"), "name": .string("All"), "builtin": .bool(true), "filter": .object([:])]),
            .object(["id": .string("t1"), "name": .string("Work"), "filter": .object([
                "accounts": .array([.string("work@example.com")]), "kind": .string("muc"), "unread": .bool(true)
            ])])
        ])
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ChatListClient.live(env)

        let tags = await client.tags()
        XCTAssertEqual(tags.map(\.id), ["t1"], "the built-in ones are the list's own")
        XCTAssertEqual(tags.first?.filter.accounts, ["work@example.com"])
        XCTAssertEqual(tags.first?.filter.kind, "muc")
        XCTAssertEqual(tags.first?.filter.unread, true)

        var tag = ChatTag(id: "", name: "Family", filter: TagFilter())
        tag.filter.chats = ["mum@example.org"]
        tag.filter.muted = false
        try await client.saveTag(tag)
        let filter = transport.args("tags", "set")["filter"]
        XCTAssertEqual(filter["chats"], .array([.string("mum@example.org")]))
        XCTAssertEqual(filter["muted"], .bool(false))
        XCTAssertEqual(filter["accounts"], .null, "empty keys are left out")
        XCTAssertEqual(transport.args("tags", "set")["id"], .null, "a new tag has no id yet")

        try await client.removeTag("t1")
        XCTAssertEqual(transport.args("tags", "remove")["id"].stringValue, "t1")

        let changes = Collected(client.tagChanges())
        defer { changes.stop() }
        await settle()
        transport.emit("tags", "Changed")
        await waitUntil { await changes.values.count == 1 }
    }
}
