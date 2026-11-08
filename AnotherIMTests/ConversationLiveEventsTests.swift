import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// The headers among a stream's events, oldest first.
private func headers(_ events: [ConversationEvent]) -> [ChatHeader] {
    events.compactMap { event in
        if case .header(let header) = event { return header }
        return nil
    }
}

private func isNotice(_ event: ConversationEvent) -> Bool {
    if case .roomNotice = event { return true }
    return false
}

/// The account's connection as `connected`, once the runtime has it.
@MainActor
private func connect(_ env: AppEnvironment, _ transport: FakeTransport) async throws {
    let runtime = try env.xmppRuntime()
    let bare = try BareJID("me@example.org")
    transport.emit("conn", "State", acc: "me@example.org", ["state": "connected"])
    await waitUntil { await runtime.state(for: bare) == .ready }
}

/// A chat's events from the moment its stream listens to the runtime.
@MainActor
private func open(_ client: ConversationClient, _ chat: ChatID, _ transport: FakeTransport) async -> Collected<ConversationEvent> {
    let pulls = transport.calls("conn", "pull").count
    let events = Collected(client.events(chat))
    await waitUntil { transport.calls("conn", "pull").count > pulls }
    await settle()
    return events
}

/// `ConversationClient.live`'s header: a contact's, a stranger's, our own
/// chat's and a room's, read from the chat list, the roster, presence,
/// OMEMO, pins, the scheduler, the timer and the room itself.
@MainActor
final class ConversationHeaderLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }
    private var club: ChatID { ChatID(account: me, jid: "club@conference.example.org") }

    private func client(_ env: AppEnvironment) -> ConversationClient {
        ConversationClient.live(env, context: LiveConversations(env))
    }

    func testAContactsHeaderIsTheirNameLastSeenKeysPinsAndWhatTheChatAllows() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "alice@example.org", "name": "  ", "callable": true]]
        answers["roster get"] = [["jid": "Alice@example.org", "name": "Ally", "subscription": "both"]]
        answers.refuse("presence get")
        answers["roster last_activity"] = ["seconds": 60, "status": ""]
        answers["omemo is_enabled"] = true
        answers["omemo trust_list"] = [
            ["jid": "alice@example.org", "device": 1, "active": true, "trust": "undecided"],
            ["jid": "alice@example.org", "device": 2, "active": false, "trust": "compromised"]
        ]
        answers["chats pinned_messages"] = [["timestamp": 10, "at": 1, "id": "a"], ["timestamp": 0, "at": 9, "id": "b"], ["timestamp": 11, "at": 3, "id": "c"]]
        answers["chats shared_pins"] = [
            ["timestamp": 11, "at": 4, "id": "s11", "message_id": "r11", "by": "alice@example.org", "own": false],
            ["timestamp": 12, "at": 2, "id": "s12", "message_id": "r12", "by": "alice@example.org", "own": false],
            ["timestamp": 0, "at": 8, "id": "s0", "message_id": "", "by": "alice@example.org", "own": false]
        ]
        answers["schedule supported"] = ["supported": true, "max_at": 3_000_000, "reason": ""]
        answers["schedule list"] = [wireRow(1), wireRow(2)]
        answers["ephemeral get_timer"] = 3600
        answers["message own_read"] = ["timestamp": 77, "unread": 2]
        answers["message history"] = [wireRow(10, ["type": "text", "body": "pinned words"])]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = try await client.history(alice, .latest, .initial)

        let header = await client.header(alice)
        XCTAssertEqual(header.title, "Ally", "the roster's name when the row has none")
        XCTAssertNil(header.address)
        XCTAssertFalse(header.isRoom)
        XCTAssertFalse(header.isSelf)
        XCTAssertTrue(header.callable)
        XCTAssertFalse(header.stranger, "in the roster under another spelling")
        XCTAssertNil(header.lock)
        guard case .lastSeen(let seen) = header.status else { return XCTFail("last seen, not \(header.status)") }
        XCTAssertEqual(seen.timeIntervalSinceNow, -60, accuracy: 10)
        XCTAssertTrue(header.encrypted)
        XCTAssertTrue(header.keysToReview, "an undecided device")
        XCTAssertFalse(header.noDevices)
        XCTAssertEqual(header.pinned.map(\.key), [11, 12, 10], "ours and everyone's, newest pin first, none not stored here")
        XCTAssertEqual(header.pinned.map(\.sharedID), ["r11", "r12", nil], "everyone's by the row's id")
        XCTAssertEqual(header.pinned.map(\.own), [true, false, true], "one pinned both ways is ours too")
        XCTAssertEqual(header.pinned.last?.preview.text, "pinned words")
        XCTAssertTrue(header.canSchedule)
        XCTAssertEqual(header.scheduleLimit, Date(microseconds: 3_000_000))
        XCTAssertEqual(header.scheduled, 2)
        XCTAssertEqual(header.ephemeral, 3600)
        XCTAssertTrue(header.canSetEphemeral)
        XCTAssertEqual(header.ownReadUpTo, 77)

        await waitUntil { !transport.calls("omemo", "prepare_chat").isEmpty }
        XCTAssertEqual(transport.args("omemo", "prepare_chat")["jid"].stringValue, "alice@example.org")
        answers["omemo trust_list"] = [["jid": "alice@example.org", "device": 1, "active": false, "trust": "trusted"]]
        let again = await client.header(alice)
        XCTAssertFalse(again.keysToReview)
        XCTAssertTrue(again.noDevices, "no device left to encrypt for")
        await settle()
        XCTAssertEqual(transport.calls("omemo", "prepare_chat").count, 1, "keys are fetched once a session")
    }

    func testAStrangersHeaderShowsTheAddressBesideTheNameTheyChose() async throws {
        let answers = Answers()
        let eve = ChatID(account: me, jid: "eve@example.org")
        answers["chatlist get"] = [["jid": "eve@example.org", "name": "Mom", "name_source": "carried"]]
        answers["presence get"] = ["show": "away"]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let header = await client.header(eve)
        XCTAssertEqual(header.title, "Mom")
        XCTAssertEqual(header.address, "eve@example.org")
        XCTAssertTrue(header.stranger)
        XCTAssertFalse(header.callable)
        XCTAssertEqual(header.status, .presence(.away))
        XCTAssertFalse(header.encrypted)
        XCTAssertTrue(transport.calls("omemo", "trust_list").isEmpty)
        XCTAssertFalse(header.canSchedule)
        XCTAssertEqual(header.scheduled, 0)
        XCTAssertNil(header.ownReadUpTo)

        answers["blocking list"] = ["Eve@example.org"]
        let blocked = await client.header(eve)
        XCTAssertEqual(blocked.lock, .blocked)
        XCTAssertFalse(blocked.stranger, "a blocked one is offered nothing")
    }

    func testAChatNobodyListsIsNamedByItsAddress() async throws {
        let answers = Answers()
        answers["presence get"] = ["show": "unavailable"]
        answers["roster last_activity"] = ["seconds": 0]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let header = await client.header(ChatID(account: me, jid: "bob@example.org"))
        XCTAssertEqual(header.title, "bob")
        XCTAssertFalse(header.isRoom)
        XCTAssertEqual(header.status, ChatHeader.Status.none)
        XCTAssertTrue(header.stranger)
        XCTAssertEqual(transport.calls("bookmarks", "get").count, 1, "no row: maybe a room we bookmarked")
    }

    func testOurOwnChatAsksNothingOfAPeer() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "notes@example.org", "self": true]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let mine = await client.header(ChatID(account: me, jid: me))
        XCTAssertTrue(mine.isSelf)
        XCTAssertEqual(mine.status, ChatHeader.Status.none)
        XCTAssertFalse(mine.canSetEphemeral)
        let notes = await client.header(ChatID(account: me, jid: "notes@example.org"))
        XCTAssertTrue(notes.isSelf, "the row says so")
        XCTAssertTrue(transport.calls("presence", "get").isEmpty)
        XCTAssertTrue(transport.calls("ephemeral", "get_timer").isEmpty)
    }

    func testARoomsHeaderIsItsMembersSubjectCallKeysAndReaders() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        answers["muc occupants"] = [
            ["nick": "ada", "jid": "me@example.org/phone", "role": "moderator", "affiliation": "owner"],
            ["nick": "bob", "jid": "bob@example.org/laptop", "role": "participant", "affiliation": "member", "show": "away"]
        ]
        answers["muc get_subject"] = "Topic"
        answers["groupcall get"] = [
            ["chat": "other@conference.example.org", "jid": "x@conference.example.org", "phase": "live", "count": 3],
            ["chat": "club@conference.example.org", "jid": "call@conference.example.org", "phase": "joining", "count": 1]
        ]
        answers["omemo room_status"] = ["jid": "club@conference.example.org", "enabled": true, "attention": 2]
        answers["message readers"] = [["timestamp": 5, "nick": "bob", "reader": "bob"], ["timestamp": 9, "nick": "carol", "reader": "carol"]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let header = await client.header(club)
        XCTAssertTrue(header.isRoom)
        XCTAssertEqual(header.title, "Club")
        XCTAssertFalse(header.callable)
        XCTAssertEqual(header.status, .members(2))
        XCTAssertEqual(header.members, [
            Occupant(nick: "ada", jid: "me@example.org", rank: .owner, presence: .online, isMe: true),
            Occupant(nick: "bob", jid: "bob@example.org", rank: .member, presence: .away)
        ])
        XCTAssertNil(header.lock)
        XCTAssertNil(header.roomExit)
        XCTAssertEqual(header.subject, "Topic")
        XCTAssertEqual(header.roomCall, RoomCall(room: "call@conference.example.org", count: 1, joined: true))
        XCTAssertTrue(header.encrypted)
        XCTAssertTrue(header.keysToReview)
        XCTAssertEqual(header.readUpTo, 9)
        XCTAssertTrue(header.canSetEphemeral, "we run the room")
        XCTAssertEqual(transport.args("ephemeral", "get_timer")["jid"].stringValue, "club@conference.example.org?join")
        await waitUntil { !transport.calls("omemo", "prepare_chat").isEmpty }
        XCTAssertEqual(transport.calls("omemo", "prepare_chat").map { $0.args["jid"].stringValue }, ["bob@example.org"], "the members but us")

        answers["groupcall get"] = [["chat": "club@conference.example.org", "jid": "call@conference.example.org", "phase": "ended", "count": 2]]
        let ended = await client.header(club)
        XCTAssertNil(ended.roomCall)
    }

    func testAVisitorReadsARoomItCannotWriteTo() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        answers["muc occupants"] = [["nick": "ada", "role": "visitor", "affiliation": "none"]]
        let (env, transport, _) = try await liveEnvironment(answers)

        let header = await client(env).header(club)
        XCTAssertEqual(header.lock, .readOnly)
        XCTAssertFalse(header.canSetEphemeral)
        XCTAssertTrue(transport.calls("muc", "get_subject").isEmpty)
    }

    func testARoomWeAreOutOfSaysWhy() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        answers["chatlist get"] = [["jid": "club@conference.example.org?join", "name": "Club", "groupchat": true, "room_state": "error", "room_reason": "not-authorized"]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let refused = await client.header(club)
        XCTAssertEqual(refused.lock, .notJoined)
        XCTAssertEqual(refused.roomExit, .refused(.password))
        XCTAssertTrue(transport.calls("muc", "get_subject").isEmpty)

        answers["chatlist get"] = []
        answers["bookmarks get"] = [["jid": "Club@conference.example.org", "autojoin": false, "room_state": "idle"]]
        let bookmarked = await client.header(club)
        XCTAssertTrue(bookmarked.isRoom, "a bookmark without a row is a room")
        XCTAssertEqual(bookmarked.title, "club")
        XCTAssertEqual(bookmarked.lock, .notJoined)
        XCTAssertEqual(bookmarked.roomExit, .left)
    }
}

/// `ConversationClient.live`'s events: each backend event of the chat as a
/// `ConversationEvent`, the header read again after a burst of changes and
/// told to every open screen of the chat, and the actions that change it.
@MainActor
final class ConversationEventsLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }
    private var club: ChatID { ChatID(account: me, jid: "club@conference.example.org") }

    private func client(_ env: AppEnvironment) -> ConversationClient {
        ConversationClient.live(env, context: LiveConversations(env))
    }

    func testTheChatsMessageEventsBecomeItsConversationEvents() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = client(env)
        let events = await open(client, alice, transport)
        defer { events.stop() }
        let chat: JSONValue = "alice@example.org"

        transport.emit("message", "New", acc: me, ["jid": "bob@example.org", "message": wireRow(99)])
        transport.emit("message", "New", acc: "work@example.com", ["jid": "alice@example.org", "message": wireRow(98)])
        transport.emit("vcard", "Update", acc: me)
        let plays: [(String, TackyArgs)] = [
            ("New", ["jid": chat, "message": wireRow(1, ["type": "text", "body": "new"])]),
            ("Edited", ["jid": "Alice@example.org", "message": wireRow(1, ["type": "text", "body": "edited"])]),
            ("Removed", ["jid": chat, "timestamp": 2]),
            ("Expired", ["jid": chat, "id": "w2", "timestamp": 2, "message_id": "m2"]),
            ("Deleted", ["acc": .string(me), "jid": chat, "ids": ["r1", "r2"]]),
            ("Status", ["jid": chat, "timestamp": 3, "server_status": "failed", "fail_reason": "encrypt", "omemo_left_out": ["bob@example.org"]]),
            ("Status", ["jid": chat, "timestamp": 3, "remote_status": "read", "fail_reason": "", "error": ""]),
            ("Status", ["jid": chat, "timestamp": 3, "server_status": "failed", "fail_reason": "upload", "error": "too large"]),
            ("Reactions", ["jid": chat, "timestamp": 4, "reactions": ["👍": ["reactors": ["bob"], "mine": true], "❤️": ["reactors": ["carol"]]]]),
            ("Confirmed", ["jid": chat, "timestamp": 5, "newtimestamp": 6, "server_status": "sent"]),
            ("Retracted", ["jid": chat, "timestamp": 7]),
            ("Tail", ["jid": chat, "timestamp": 8]),
            ("ChatState", ["jid": chat, "state": "composing", "nick": ""]),
            ("Cleared", ["jid": ""]),
            ("CatchupStarted", ["jid": ""]),
            ("CatchupDone", ["jid": "", "count": 4]),
            ("CatchupDone", ["jid": chat, "count": 2])
        ]
        for (name, args) in plays {
            transport.emit("message", name, acc: me, args)
        }
        await waitUntil { await events.values.count >= plays.count }
        await settle()
        let values = events.values
        XCTAssertEqual(values.count, plays.count, "another chat's, another account's and another kind say nothing")
        guard case .new(let new) = values.first, case .edited(let edited) = values.dropFirst().first else {
            return XCTFail("new, then edited: \(values)")
        }
        XCTAssertEqual(new.key, 1)
        XCTAssertEqual(new.body, "new")
        XCTAssertEqual(edited.body, "edited", "the chat in any case")
        XCTAssertEqual(Array(values.dropFirst(2)), [
            .removed(2),
            .removed(2),
            .deleted(["r1", "r2"]),
            .delivery(3, DeliveryChange(server: "failed", failReason: "encrypt", encryptFailed: true, leftOut: ["bob@example.org"])),
            .delivery(3, DeliveryChange(remote: "read", failReason: "")),
            .delivery(3, DeliveryChange(server: "failed", failReason: "too large")),
            .reactions(4, [Reaction(emoji: "❤️", reactors: ["carol"], mine: false), Reaction(emoji: "👍", reactors: ["bob"], mine: true)]),
            .confirmed(5, newKey: 6, DeliveryChange(server: "sent")),
            .retracted(7),
            .tail(8),
            .chatState(nick: nil, state: "composing"),
            .cleared,
            .catchUpStarted,
            .catchUpDone(stored: 4, ofChat: false),
            .catchUpDone(stored: 2, ofChat: true)
        ])
    }

    func testARoomHearsItsOwnCatchUpAndItsMembersTyping() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)
        let events = await open(client, club, transport)
        defer { events.stop() }

        transport.emit("message", "CatchupStarted", acc: me, ["jid": ""])
        transport.emit("message", "CatchupStarted", acc: me, ["jid": "club@conference.example.org?join"])
        transport.emit("message", "CatchupDone", acc: me, ["jid": "club@conference.example.org?join", "count": 3])
        transport.emit("message", "ChatState", acc: me, ["jid": "club@conference.example.org?join", "state": "paused", "nick": "bob"])
        transport.emit("message", "New", acc: me, [
            "jid": "club@conference.example.org?join",
            "message": wireRow(1, ["type": "text", "body": "hello"], ["from_jid": "club@conference.example.org/bob", "chat_jid": "club@conference.example.org?join"])
        ])
        await waitUntil { await events.values.count >= 4 }
        await settle()
        XCTAssertEqual(Array(events.values.prefix(3)), [.catchUpStarted, .catchUpDone(stored: 3, ofChat: true), .chatState(nick: "bob", state: "paused")], "the account's bracket is not a room's")
        guard case .new(let new) = events.values.last else { return XCTFail("a new row last") }
        XCTAssertEqual(new.sender.name, "bob")
        XCTAssertEqual(events.values.count, 4)
    }

    func testWhatChangesTheHeaderReadsItAgainOnceABurstIsOver() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "alice@example.org", "name": "Alice"]]
        answers["message own_read"] = ["timestamp": 5, "unread": 1]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        let events = await open(client, alice, transport)
        defer { events.stop() }
        let reads = transport.calls("chatlist", "get").count

        let changes: [(String, String, TackyArgs)] = [
            ("presence", "Changed", ["jid": "alice@example.org"]), ("chats", "PinnedMessages", ["jid": "alice@example.org"]),
            ("ephemeral", "TimerChanged", ["jid": "alice@example.org"]), ("schedule", "Changed", ["chat": "alice@example.org"]),
            ("chatlist", "Item", ["item": ["jid": "alice@example.org", "name": "Alice"]]), ("blocking", "Changed", ["list": []]),
            ("roster", "Changed", ["jid": "bob@example.org"]), ("omemo", "Enabled", ["jid": "alice@example.org", "value": true]),
            ("omemo", "TrustList", ["jid": "alice@example.org", "trustList": []]), ("muc", "Joined", ["jid": "club@conference.example.org", "nick": "ada"])
        ]
        for (module, name, args) in changes {
            transport.emit(module, name, acc: me, args)
        }
        await waitUntil { await !headers(events.values).isEmpty }
        try await Task.sleep(for: .milliseconds(400))
        let read = headers(events.values)
        XCTAssertEqual(read.count, 1, "one read for the burst")
        XCTAssertEqual(transport.calls("chatlist", "get").count, reads + 1)
        XCTAssertEqual(read.first?.title, "Alice")
        XCTAssertNil(read.first?.ownReadUpTo, "\"New messages\" stays where it was")

        transport.emit("presence", "Changed", acc: me, ["jid": "bob@example.org"])
        transport.emit("chatlist", "Item", acc: me, ["item": ["jid": "bob@example.org"]])
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(headers(events.values).count, 1, "another chat's changes read nothing")

        transport.emit("conn", "State", acc: me, ["state": "connected"])
        await waitUntil { await headers(events.values).count == 2 }
        XCTAssertTrue(events.values.contains(.online(true)))
    }

    func testTwoScreensOfAChatShareOneReadOfTheHeader() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "alice@example.org", "name": "Alice"]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        let first = await open(client, alice, transport)
        let second = await open(client, alice, transport)
        defer { first.stop(); second.stop() }
        let reads = transport.calls("chatlist", "get").count

        transport.emit("presence", "Changed", acc: me, ["jid": "alice@example.org"])
        await waitUntil { await !headers(first.values).isEmpty }
        await waitUntil { await !headers(second.values).isEmpty }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(transport.calls("chatlist", "get").count, reads + 1, "one read, not one per screen")
        XCTAssertEqual(headers(first.values).count, 1)
        XCTAssertEqual(headers(second.values).count, 1)
    }

    func testAClosingScreenLeavesTheOtherScreensOfTheChatTheirHeader() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)
        let offline = await expectXMPPError { try await client.addContact(alice) }
        XCTAssertEqual(offline, .offline, "#8: Add says so offline")
        XCTAssertTrue(transport.calls("roster", "add").isEmpty)

        try await connect(env, transport)
        let first = await open(client, alice, transport)
        let second = await open(client, alice, transport)
        defer { second.stop() }
        answers["roster get"] = [["jid": "alice@example.org", "subscription": "none"]]
        try await client.addContact(alice)
        XCTAssertEqual(transport.args("roster", "add")["jid"].stringValue, "alice@example.org")
        await waitUntil { await headers(first.values).count == 1 }
        await waitUntil { await headers(second.values).count == 1 }
        XCTAssertEqual(headers(second.values).last?.stranger, false, "in the roster now")

        first.stop()
        await settle()
        try await client.setPinned(alice, 3, true)
        await waitUntil { await headers(second.values).count == 2 }
        XCTAssertEqual(headers(first.values).count, 1, "the closed screen hears nothing more")

        second.stop()
        await settle()
        let reads = transport.calls("chatlist", "get").count
        try await client.block(alice)
        XCTAssertEqual(transport.calls("chatlist", "get").count, reads, "no screen open: nothing read")
    }

    func testBlockingTellsTheScreenAndARefusalSaysSo() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)
        let events = await open(client, alice, transport)
        defer { events.stop() }

        answers["blocking list"] = ["alice@example.org"]
        try await client.block(alice)
        XCTAssertEqual(transport.args("blocking", "block")["jid"], ["alice@example.org"])
        await waitUntil { await headers(events.values).count == 1 }
        XCTAssertEqual(headers(events.values).last?.lock, .blocked)
        answers["blocking list"] = []
        try await client.unblock(alice)
        XCTAssertEqual(transport.args("blocking", "unblock")["jid"], ["alice@example.org"])
        await waitUntil { await headers(events.values).count == 2 }
        XCTAssertNil(headers(events.values).last?.lock)

        answers.refuse("blocking block", "feature-not-implemented")
        answers.refuse("blocking unblock", "feature-not-implemented")
        let block = await expectXMPPError { try await client.block(alice) }
        XCTAssertEqual(block, XMPPError(.backend, "feature-not-implemented"))
        let unblock = await expectXMPPError { try await client.unblock(alice) }
        XCTAssertEqual(unblock, XMPPError(.backend, "feature-not-implemented"))

        try await client.reportSpam(alice)
        XCTAssertEqual(transport.args("blocking", "report")["jid"].stringValue, "alice@example.org")
    }

    func testARejoinForcesTheBookmarkOrWritesItAgain() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        answers["bookmarks get"] = [["jid": "Club@conference.example.org", "autojoin": true, "nick": "ada", "password": "pw"]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)

        try await client.rejoin(club, nil, nil)
        XCTAssertEqual(transport.args("bookmarks", "force_join")["jid"].stringValue, "club@conference.example.org")
        XCTAssertTrue(transport.calls("bookmarks", "item").isEmpty, "an autojoin bookmark is joined as it is")
        XCTAssertEqual(transport.args("chatlist", "reopen")["jid"].stringValue, "club@conference.example.org?join")

        try await client.rejoin(club, "ada2", nil)
        var item = transport.args("bookmarks", "item")
        XCTAssertEqual(item["nick"].stringValue, "ada2")
        XCTAssertEqual(item["password"].stringValue, "pw")
        XCTAssertTrue(item["autojoin"].boolValue)
        try await client.rejoin(club, nil, "secret")
        item = transport.args("bookmarks", "item")
        XCTAssertEqual(item["nick"].stringValue, "ada")
        XCTAssertEqual(item["password"].stringValue, "secret")

        answers["bookmarks get"] = []
        try await client.rejoin(club, nil, nil)
        item = transport.args("bookmarks", "item")
        XCTAssertEqual(item["nick"], .null, "no bookmark: written afresh")
        XCTAssertEqual(item["password"], .null)
        XCTAssertEqual(transport.calls("bookmarks", "force_join").count, 1)

        answers["bookmarks get"] = [["jid": "club@conference.example.org", "autojoin": true]]
        answers.refuse("bookmarks force_join", "not-allowed")
        let refused = await expectXMPPError { try await client.rejoin(club, nil, nil) }
        XCTAssertEqual(refused, XMPPError(.backend, "not-allowed"))
    }

    func testAGroupCallJoinsTheRoomsCallOrStartsOne() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)

        try await client.groupCall(club, true)
        XCTAssertEqual(transport.args("groupcall", "start")["chat"].stringValue, "club@conference.example.org")
        XCTAssertTrue(transport.args("groupcall", "start")["video"].boolValue)

        answers["groupcall get"] = [["chat": "club@conference.example.org", "jid": "call@conference.example.org", "phase": "live", "count": 2]]
        _ = await client.header(club)
        try await client.groupCall(club, false)
        XCTAssertEqual(transport.args("groupcall", "join")["jid"].stringValue, "call@conference.example.org")
        XCTAssertFalse(transport.args("groupcall", "join")["video"].boolValue)
        XCTAssertEqual(transport.calls("groupcall", "start").count, 1)

        answers.refuse("groupcall join", "full")
        let refused = await expectXMPPError { try await client.groupCall(club, true) }
        XCTAssertEqual(refused, XMPPError(.backend, "full"))
    }

    func testTheRoomsOwnEventsSayWhyWeAreOutOfIt() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        answers["chatlist get"] = [["jid": "club@conference.example.org?join", "name": "Club", "groupchat": true, "room_state": "idle"]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        let first = await client.header(club)
        XCTAssertEqual(first.roomExit, .left)
        let events = await open(client, club, transport)
        defer { events.stop() }
        let room: JSONValue = "club@conference.example.org"

        func exitAfter(_ name: String, _ args: TackyArgs) async -> RoomExit? {
            let count = headers(events.values).count
            var args = args
            args["jid"] = room
            transport.emit("muc", name, acc: me, args)
            await waitUntil { await headers(events.values).count > count }
            return headers(events.values).last?.roomExit
        }
        let kicked = await exitAfter("Kicked", ["nick": "ada", "actor": "mod", "reason": "spam"])
        XCTAssertEqual(kicked, .kicked(by: "mod", reason: "spam"))
        let joined = await exitAfter("Joined", ["nick": "ada"])
        XCTAssertEqual(joined, .left, "back in: the row's word again")
        let left = await exitAfter("Left", ["nick": "ada", "involuntary": true, "codes": [307]])
        XCTAssertEqual(left, .kicked(by: "", reason: ""))
        _ = await exitAfter("Joined", ["nick": "ada"])
        let unavailable = await exitAfter("Unavailable", ["nick": "ada", "codes": [110, 301]])
        XCTAssertEqual(unavailable, .banned(by: "", reason: ""))
        _ = await exitAfter("Joined", ["nick": "ada"])
        let banned = await exitAfter("Banned", ["nick": "ada", "actor": "owner", "reason": "rude"])
        XCTAssertEqual(banned, .banned(by: "owner", reason: "rude"))
        let destroyed = await exitAfter("Destroyed", ["reason": "closed"])
        XCTAssertEqual(destroyed, .destroyed(reason: "closed"))
        _ = await exitAfter("Joined", ["nick": "ada"])
        let someoneElse = await exitAfter("Kicked", ["nick": "bob", "actor": "mod"])
        XCTAssertEqual(someoneElse, .left, "bob's kick is not ours")
        let error = await exitAfter("Error", ["error": "not-authorized"])
        XCTAssertEqual(error, .refused(.password), "out of the room, an error is a refused join")
    }

    func testARoomsDeclineAndAFailedCallAreNotices() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)
        let events = await open(client, club, transport)
        defer { events.stop() }

        transport.emit("muc", "Decline", acc: me, ["jid": "club@conference.example.org", "from": "bob@example.org", "reason": "busy"])
        transport.emit("groupcall", "StartFailed", acc: me, ["chat": "club@conference.example.org", "reason": "no room"])
        transport.emit("groupcall", "StartFailed", acc: me, ["chat": "other@conference.example.org", "reason": "not ours"])
        await waitUntil { await events.values.filter(isNotice).count >= 2 }
        await settle()
        let notices = events.values.filter(isNotice)
        XCTAssertEqual(notices, [.roomNotice(.declined(who: "bob@example.org", reason: "busy")), .roomNotice(.callFailed(reason: "no room"))])
    }
}
