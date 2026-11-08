import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A stored row as `message history` answers it: its key, its content, and any other fields.
func wireRow(_ key: Int64, _ content: JSONValue = ["type": "text", "body": "hi"], _ fields: [String: JSONValue] = [:]) -> JSONValue {
    var object = fields
    object["timestamp"] = .number(Double(key))
    object["content"] = content
    return .object(object)
}

/// The room `club` as the chat list tells it, with ada (us) and bob in it.
func answerTheClubRoom(_ answers: Answers) {
    answers["chatlist get"] = [["jid": "club@conference.example.org?join", "name": "Club", "groupchat": true]]
    answers["muc my_nick"] = "ada"
    answers["muc occupants"] = [
        ["nick": "ada", "jid": "me@example.org/phone", "role": "moderator", "affiliation": "owner"],
        ["nick": "bob", "jid": "bob@example.org/laptop", "role": "participant", "affiliation": "member"]
    ]
}

/// Run `work` and hand back the error it threw as an `XMPPError`; a work that does not throw fails the test.
@MainActor
func expectXMPPError<T>(_ work: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async -> XMPPError? {
    do {
        _ = try await work()
        XCTFail("expected an error", file: file, line: line)
        return nil
    } catch {
        return error as? XMPPError
    }
}

/// `ConversationClient.live`, the requests: pages and jumps, the sends and
/// what is done to a row, marks, drafts, search, pins, invitations, polls,
/// stickers, the scheduler and link previews, each as its frame.
@MainActor
final class ConversationLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }
    private var club: ChatID { ChatID(account: me, jid: "club@conference.example.org") }

    private func client(_ env: AppEnvironment) -> ConversationClient {
        ConversationClient.live(env, context: LiveConversations(env))
    }

    /// The rows a page answered, as the screen holds them.
    private func rows(_ client: ConversationClient, _ answers: Answers, _ wires: [JSONValue]) async throws -> [MessageItem] {
        answers["message history"] = .array(wires)
        return try await client.history(alice, .latest, .initial)
    }

    func testThePagesOfAChatAreHistoryRequestsUnderTheirDirectionsTag() async throws {
        let answers = Answers()
        answers["message history"] = [wireRow(10), wireRow(11, ["type": "text", "body": "second"])]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let latest = try await client.history(alice, .latest, .initial)
        XCTAssertEqual(latest.map(\.key), [10, 11])
        XCTAssertEqual(latest.last?.body, "second")
        var args = transport.args("message", "history")
        XCTAssertEqual(args["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(args["tag"].stringValue, "anotherim/alice@example.org/initial")
        XCTAssertEqual(args["before"], .null)
        XCTAssertEqual(args["after"], .null)

        _ = try await client.history(alice, .before(10), .older)
        args = transport.args("message", "history")
        XCTAssertEqual(args["before"].int64Value, 10)
        XCTAssertEqual(args["tag"].stringValue, "anotherim/alice@example.org/older")
        _ = try await client.history(alice, .after(11), .newer)
        args = transport.args("message", "history")
        XCTAssertEqual(args["after"].int64Value, 11)
        XCTAssertEqual(args["tag"].stringValue, "anotherim/alice@example.org/newer")

        await client.cancel(alice, .older)
        XCTAssertEqual(transport.args("message", "cancel")["tag"].stringValue, "anotherim/alice@example.org/older")

        answers.refuse("message history", "item-not-found")
        let refused = await expectXMPPError { try await client.history(alice, .latest, .fresh) }
        XCTAssertEqual(refused, XMPPError(.backend, "item-not-found"))
    }

    func testAChatOpenedWithCapitalsReachesTheSameFramesAsItsLowercaseSpelling() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = client(env)
        let shouted = ChatID(account: "Me@Example.org", jid: "Bob@Example.ORG")
        XCTAssertEqual(shouted, ChatID(account: me, jid: "bob@example.org"), "#11: one spelling per chat")

        _ = try await client.history(shouted, .latest, .initial)
        XCTAssertEqual(transport.args("message", "history")["acc"].stringValue, me)
        XCTAssertEqual(transport.args("message", "history")["chat"].stringValue, "bob@example.org")
        XCTAssertEqual(transport.args("message", "history")["tag"].stringValue, "anotherim/bob@example.org/initial")
        try await client.send(shouted, OutgoingText(text: "hi"))
        XCTAssertEqual(transport.args("message", "send")["chat"].stringValue, "bob@example.org")
        await client.saveDraft(shouted, "draft")
        XCTAssertEqual(transport.args("chats", "draft")["jid"].stringValue, "bob@example.org")
    }

    func testARoomsFramesGoToItsJoinAddressOnceItsHeaderSaysItIsOne() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        _ = try await client.history(club, .latest, .initial)
        XCTAssertEqual(transport.args("message", "history")["chat"].stringValue, "club@conference.example.org", "not known as a room yet")
        let header = await client.header(club)
        XCTAssertTrue(header.isRoom)
        _ = try await client.history(club, .latest, .initial)
        XCTAssertEqual(transport.args("message", "history")["chat"].stringValue, "club@conference.example.org?join")
        XCTAssertEqual(transport.args("message", "history")["tag"].stringValue, "anotherim/club@conference.example.org/initial")
    }

    func testAJumpToAStampIsAGotoAndItsAnswerThePageAroundIt() async throws {
        let answers = Answers()
        answers["message goto"] = ["messages": [wireRow(5), wireRow(6)], "anchor": 5, "bounded_before": true, "bounded_after": false]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let found = try await client.jump(alice, .key(5))
        XCTAssertEqual(found.anchor, 5)
        XCTAssertEqual(found.messages.map(\.key), [5, 6])
        XCTAssertTrue(found.reachesOldest)
        XCTAssertFalse(found.reachesNewest)
        let args = transport.args("message", "goto")
        XCTAssertEqual(args["date"].int64Value, 5)
        XCTAssertEqual(args["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(args["tag"].stringValue, "anotherim/alice@example.org/jump")

        answers["message goto"] = ["messages": [], "bounded_after": true]
        let missing = try await client.jump(alice, .key(99))
        XCTAssertNil(missing.anchor, "anchor 0: not found")
        XCTAssertTrue(missing.reachesNewest)

        answers.refuse("message goto", "item-not-found")
        let refused = await expectXMPPError { try await client.jump(alice, .key(5)) }
        XCTAssertEqual(refused, XMPPError(.backend, "item-not-found"))
    }

    func testAJumpToWhatARowAnswersGoesByTheRepliesIds() async throws {
        let answers = Answers()
        answers["message goto_reply"] = ["messages": [wireRow(3)], "anchor": 3]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        let page = try await rows(client, answers, [
            wireRow(20, ["type": "text", "body": "yes"], ["reply_id": "abc", "reply_to": "bob@example.org", "reply_to_ts": 3]),
            wireRow(21)
        ])

        let reply = try await client.jump(alice, .reply(of: page[0]))
        XCTAssertEqual(reply.anchor, 3)
        XCTAssertEqual(reply.messages.map(\.key), [3])
        let args = transport.args("message", "goto_reply")
        XCTAssertEqual(args["reply_id"].stringValue, "abc")
        XCTAssertEqual(args["reply_to"].stringValue, "bob@example.org")
        XCTAssertEqual(args["tag"].stringValue, "anotherim/alice@example.org/jump")

        let plain = try await client.jump(alice, .reply(of: page[1]))
        XCTAssertNil(plain.anchor)
        XCTAssertTrue(plain.messages.isEmpty)
        let unknown = MessageItem(TackyMessage(wireRow(77, ["type": "text"], ["reply_id": "zzz"])), me: me, inRoom: false)
        let notHeld = try await client.jump(alice, .reply(of: unknown))
        XCTAssertNil(notHeld.anchor, "a row this chat never paged is not looked up")
        XCTAssertEqual(transport.calls("message", "goto_reply").count, 1)

        answers.refuse("message goto_reply", "item-not-found")
        let refused = await expectXMPPError { try await client.jump(alice, .reply(of: page[0])) }
        XCTAssertEqual(refused, XMPPError(.backend, "item-not-found"))
    }

    func testASendCarriesTheReplyTheSilenceTheTimeAndNoPreview() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)

        var text = OutgoingText(text: "hi", reply: 7, silent: true)
        text.linkPreview = false
        text.at = Date(timeIntervalSince1970: 1_800_000_000)
        try await client.send(alice, text)
        var args = transport.args("message", "send")
        XCTAssertEqual(args["body"].stringValue, "hi")
        XCTAssertEqual(args["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(args["reply_to_ts"].int64Value, 7)
        XCTAssertTrue(args["silent"].boolValue)
        XCTAssertNotEqual(args["link_preview"], .null)
        XCTAssertFalse(args["link_preview"].boolValue)
        XCTAssertEqual(args["at"].int64Value, 1_800_000_000_000_000, "microseconds")

        try await client.send(alice, OutgoingText(text: "plain\u{1}"))
        args = transport.args("message", "send")
        XCTAssertEqual(args["body"].stringValue, "plain\u{1}", "a 1:1's body goes as typed")
        for key in ["reply_to_ts", "silent", "link_preview", "at", "mentions"] {
            XCTAssertEqual(args[key], .null, key)
        }

        answers.refuse("message send", "not-acceptable")
        let refused = await expectXMPPError { try await client.send(alice, OutgoingText(text: "no")) }
        XCTAssertEqual(refused, XMPPError(.backend, "not-acceptable"))
    }

    func testARoomsSendIsMadeXMLSafeAndNamesTheMembersItMentions() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)

        try await client.send(club, OutgoingText(text: "hey @bob\u{1}"))
        let args = transport.args("message", "send")
        XCTAssertEqual(args["chat"].stringValue, "club@conference.example.org?join")
        XCTAssertEqual(args["body"].stringValue, "hey @bob", "a control character is dropped")
        XCTAssertEqual(args["mentions"].arrayValue.count, 1)

        try await client.send(club, OutgoingText(text: "hey @nobody"))
        XCTAssertEqual(transport.args("message", "send")["mentions"], .null, "no member by that nick")
    }

    func testAnEditOfWordsIsAnEditAndOfAFileItsCaption() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)
        let page = try await rows(client, answers, [
            wireRow(1, ["type": "text", "body": "old"], ["is_outgoing": true]),
            wireRow(2, ["type": "media", "caption": "old", "attachments": [["url": "https://files.example.org/a.png", "mime": "image/png"]]], ["is_outgoing": true])
        ])
        XCTAssertEqual(page[1].kind, .media)

        try await client.edit(alice, page[0], "new")
        XCTAssertEqual(transport.args("message", "edit")["body"].stringValue, "new")
        XCTAssertEqual(transport.args("message", "edit")["timestamp"].int64Value, 1)
        try await client.edit(alice, page[0], "")
        XCTAssertEqual(transport.calls("message", "edit").count, 1, "no words: nothing to send")

        try await client.edit(alice, page[1], "")
        XCTAssertEqual(transport.args("message", "set_caption")["caption"].stringValue, "", "a caption removed")
        XCTAssertEqual(transport.args("message", "set_caption")["timestamp"].int64Value, 2)
        XCTAssertEqual(transport.calls("message", "edit").count, 1)
        answers.refuse("message set_caption", "forbidden")
        let refused = await expectXMPPError { try await client.edit(alice, page[1], "x") }
        XCTAssertEqual(refused, XMPPError(.backend, "forbidden"))
    }

    func testWhatIsDoneToARowGoesUnderItsStamp() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)
        let page = try await rows(client, answers, [
            wireRow(1, ["type": "text", "body": "words"], ["is_outgoing": true, "server_status": "failed"]),
            wireRow(2, ["type": "media", "attachments": [["url": "", "path": "/tmp/never-uploaded.png"]]], ["is_outgoing": true])
        ])

        await client.retract(alice, page[0])
        XCTAssertEqual(transport.args("message", "retract")["timestamp"].int64Value, 1)
        try await client.react(alice, page[0], "👍")
        XCTAssertEqual(transport.args("message", "react")["emoji"].stringValue, "👍")
        XCTAssertEqual(transport.args("message", "react")["timestamp"].int64Value, 1)
        answers.refuse("message react", "not one emoji")
        let refused = await expectXMPPError { try await client.react(alice, page[0], "ab") }
        XCTAssertEqual(refused, XMPPError(.backend, "not one emoji"))

        await client.resend(alice, page[0])
        XCTAssertEqual(transport.args("message", "resend")["timestamp"].int64Value, 1)
        XCTAssertEqual(transport.args("message", "resend")["plaintext"].boolValue, false)
        await client.resend(alice, page[1])
        XCTAssertEqual(transport.args("message", "retry_upload")["timestamp"].int64Value, 2, "a file that never went up goes up again")
        XCTAssertEqual(transport.calls("message", "resend").count, 1)
        await client.sendPlaintext(alice, page[0])
        XCTAssertTrue(transport.args("message", "resend")["plaintext"].boolValue)

        await client.forward(alice, page[0], club)
        XCTAssertEqual(transport.args("message", "forward")["to"].stringValue, "club@conference.example.org?join")
        await client.forward(alice, page[0], ChatID(account: me, jid: "bob@example.org"))
        XCTAssertEqual(transport.args("message", "forward")["to"].stringValue, "bob@example.org")
        XCTAssertEqual(transport.args("message", "forward")["chat"].stringValue, "alice@example.org")

        try await client.selectAction(alice, page[0], "yes")
        XCTAssertEqual(transport.args("message", "select_action")["id"].stringValue, "yes")
        XCTAssertEqual(transport.args("message", "select_action")["timestamp"].int64Value, 1)
        answers.refuse("message select_action", "gone")
        let action = await expectXMPPError { try await client.selectAction(alice, page[0], "no") }
        XCTAssertEqual(action, XMPPError(.backend, "gone"))
    }

    func testTheEarlierFormsAndTheReadersOfARow() async throws {
        let answers = Answers()
        answers["message revisions"] = [["timestamp": 1_000_000, "body": "first"], ["timestamp": 2_000_000, "body": "second"]]
        answers["message readers"] = [["nick": "", "reader": "bob@example.org", "timestamp": 1], ["nick": "Carol", "reader": "carol@example.org", "timestamp": 1]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        let page = try await rows(client, answers, [wireRow(1)])

        let revisions = try await client.revisions(alice, page[0])
        XCTAssertEqual(revisions, [Revision(date: Date(microseconds: 1_000_000), body: "first"), Revision(date: Date(microseconds: 2_000_000), body: "second")])
        XCTAssertEqual(transport.args("message", "revisions")["timestamp"].int64Value, 1)
        answers.refuse("message revisions")
        do {
            _ = try await client.revisions(alice, page[0])
            XCTFail("a refusal throws")
        } catch {}

        let readers = await client.readers(alice, page[0])
        XCTAssertEqual(readers, ["bob@example.org", "Carol"], "the nick, else the address")
        XCTAssertEqual(transport.args("message", "readers")["timestamp"].int64Value, 1)
        answers.refuse("message readers")
        let none = await client.readers(alice, page[0])
        XCTAssertEqual(none, [])
    }

    func testReadMarksAndTypingAreAOneToOnesAndNotOurOwnChats() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        await client.markRead(alice, 9)
        XCTAssertEqual(transport.args("message", "mark_own_read")["timestamp"].int64Value, 9)
        XCTAssertEqual(transport.args("message", "mark_displayed")["timestamp"].int64Value, 9)
        _ = await client.header(club)
        await client.markRead(club, 10)
        XCTAssertEqual(transport.args("message", "mark_own_read")["chat"].stringValue, "club@conference.example.org?join")
        XCTAssertEqual(transport.calls("message", "mark_displayed").count, 1, "no XEP-0333 marker into a room")

        await client.chatState(alice, "composing")
        XCTAssertEqual(transport.args("message", "chat_state")["state"].stringValue, "composing")
        let mine = ChatID(account: me, jid: me)
        let header = await client.header(mine)
        XCTAssertTrue(header.isSelf)
        await client.chatState(mine, "composing")
        XCTAssertEqual(transport.calls("message", "chat_state").count, 1, "nobody to tell in our own chat")
    }

    func testADraftIsTheChatsOwnUnderEitherSpelling() async throws {
        let answers = Answers()
        answerTheClubRoom(answers)
        answers["chats drafts"] = [
            "alice@example.org": ["text": "draft", "ts": "2026-09-25T10:00:00Z"],
            "club@conference.example.org": ["text": "room draft", "ts": 1_700_000_000]
        ]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        _ = await client.header(club)

        let draft = await client.draft(alice)
        XCTAssertEqual(draft.text, "draft")
        XCTAssertEqual(draft.date, try Date("2026-09-25T10:00:00Z", strategy: .iso8601))
        let room = await client.draft(club)
        XCTAssertEqual(room.text, "room draft", "a room's draft under its bare address")
        XCTAssertEqual(room.date, Date(timeIntervalSince1970: 1_700_000_000))
        let none = await client.draft(ChatID(account: me, jid: "bob@example.org"))
        XCTAssertEqual(none.text, "")
        XCTAssertNil(none.date)
        answers.refuse("chats drafts")
        let refused = await client.draft(alice)
        XCTAssertEqual(refused.text, "")

        await client.saveDraft(club, "later")
        XCTAssertEqual(transport.args("chats", "draft")["jid"].stringValue, "club@conference.example.org?join")
        XCTAssertEqual(transport.args("chats", "draft")["text"].stringValue, "later")
    }

    func testASearchCancelsTheLastAndAnswersHits() async throws {
        let answers = Answers()
        answers["message search"] = ["messages": [wireRow(40, ["type": "text", "body": "found it"])], "complete": true]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let hits = try await client.search(alice, "found")
        XCTAssertEqual(hits.map(\.key), [40])
        XCTAssertEqual(hits.first?.chat, alice)
        XCTAssertEqual(hits.first?.isRoom, false)
        XCTAssertEqual(hits.first?.preview.text, "found it")
        XCTAssertEqual(transport.sentMethods.filter { $0.hasPrefix("message ") }, ["message cancel", "message search"])
        XCTAssertEqual(transport.args("message", "cancel")["tag"].stringValue, "anotherim/alice@example.org/jump/search")
        let args = transport.args("message", "search")
        XCTAssertEqual(args["query"].stringValue, "found")
        XCTAssertEqual(args["limit"].intValue, 50)
        XCTAssertEqual(args["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(args["tag"].stringValue, "anotherim/alice@example.org/jump/search")

        answers.refuse("message search", "bad query")
        do {
            _ = try await client.search(alice, "x")
            XCTFail("a refusal throws")
        } catch {}
    }

    func testPinsAndEncryptionAreTheChatsSwitches() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)
        let reads = transport.calls("chatlist", "get").count

        try await client.setPinned(alice, 5, true)
        XCTAssertEqual(transport.args("chats", "pin_message")["timestamp"].int64Value, 5)
        XCTAssertEqual(transport.args("chats", "pin_message")["jid"].stringValue, "alice@example.org")
        try await client.setPinned(alice, 5, false)
        XCTAssertEqual(transport.args("chats", "unpin_message")["timestamp"].int64Value, 5)
        answers.refuse("chats pin_message", "too many")
        let refused = await expectXMPPError { try await client.setPinned(alice, 6, true) }
        XCTAssertEqual(refused, XMPPError(.backend, "too many"))
        XCTAssertEqual(transport.calls("chatlist", "get").count, reads, "no screen open: no header read again")

        try await client.setSharedPin(alice, "r5", true)
        XCTAssertEqual(transport.args("chats", "pin_shared")["id"].stringValue, "r5")
        XCTAssertEqual(transport.args("chats", "pin_shared")["jid"].stringValue, "alice@example.org")
        try await client.setSharedPin(alice, "r5", false)
        XCTAssertEqual(transport.args("chats", "unpin_shared")["id"].stringValue, "r5")
        answers.refuse("chats pin_shared", "not mutual")
        let notMutual = await expectXMPPError { try await client.setSharedPin(alice, "r6", true) }
        XCTAssertEqual(notMutual, XMPPError(.backend, "not mutual"))

        var stored = MessageItem(key: 5, sender: Sender(jid: "alice@example.org", name: "Alice"))
        stored.rowID = "r5"
        let unstored = MessageItem(key: 6, sender: Sender(jid: "alice@example.org", name: "Alice"))
        try await client.deleteForMe(alice, [stored, unstored])
        XCTAssertEqual(transport.args("message", "delete")["ids"], ["r5"], "only what is stored has an id")
        XCTAssertEqual(transport.args("message", "delete")["chat"].stringValue, "alice@example.org")
        let deletes = transport.calls("message", "delete").count
        try await client.deleteForMe(alice, [unstored])
        XCTAssertEqual(transport.calls("message", "delete").count, deletes, "nothing to delete asks nothing")

        await client.setEncrypted(alice, true)
        XCTAssertEqual(transport.args("omemo", "set_enabled")["jid"].stringValue, "alice@example.org")
        XCTAssertTrue(transport.args("omemo", "set_enabled")["value"].boolValue)
        answers.refuse("omemo set_enabled", "no keys")
        await client.setEncrypted(alice, false)
        XCTAssertEqual(transport.calls("omemo", "set_enabled").count, 2, "a refusal is the header's to show")
    }

    func testAnInvitationIsARoomsOrACallsAndSoIsItsAnswer() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)
        let page = try await rows(client, answers, [
            wireRow(30, ["type": "invite", "room": "club@conference.example.org"]),
            wireRow(31, ["type": "call_invite", "room": "call@conference.example.org", "video": true])
        ])
        XCTAssertEqual(page[0].kind, .invitation(room: "club@conference.example.org", video: nil))
        XCTAssertEqual(page[1].kind, .invitation(room: "call@conference.example.org", video: true))

        try await client.acceptInvitation(alice, page[0])
        XCTAssertEqual(transport.args("muc", "accept_invite")["timestamp"].int64Value, 30)
        XCTAssertEqual(transport.args("muc", "accept_invite")["chat"].stringValue, "alice@example.org")
        try await client.acceptInvitation(alice, page[1])
        XCTAssertEqual(transport.args("groupcall", "join")["timestamp"].int64Value, 31)
        XCTAssertTrue(transport.args("groupcall", "join")["video"].boolValue)
        try await client.declineInvitation(alice, page[0])
        XCTAssertEqual(transport.args("muc", "decline_invite")["timestamp"].int64Value, 30)
        try await client.declineInvitation(alice, page[1])
        XCTAssertEqual(transport.args("groupcall", "decline")["timestamp"].int64Value, 31)

        answers.refuse("muc accept_invite", "gone")
        answers.refuse("groupcall decline", "ended")
        let accept = await expectXMPPError { try await client.acceptInvitation(alice, page[0]) }
        XCTAssertEqual(accept, XMPPError(.backend, "gone"))
        let decline = await expectXMPPError { try await client.declineInvitation(alice, page[1]) }
        XCTAssertEqual(decline, XMPPError(.backend, "ended"))
    }
}
