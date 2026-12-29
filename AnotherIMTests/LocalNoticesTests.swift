import Foundation
import XCTest
@testable import AnotherIM

/// The live session's notices (LocalNotices) and the chats on screen
/// (ChatLooking), over the fake transport; and how a push and the app's own
/// notice of one chat replace each other (AppNoticeFold).
@MainActor
final class LocalNoticesTests: XCTestCase {
    final class FakeCenter: LocalNoticeCenter {
        var posted: [LocalNotice] = []
        var shown: [AppNoticeFold.Delivered] = []
        var removed: [String] = []
        /// when the notices it posts say they came
        var today: Date?
        /// what happens while a notice is on its way
        var whilePosting: (() async -> Void)?

        func post(_ notice: LocalNotice) async {
            await whilePosting?()
            posted.append(notice)
            shown.removeAll { $0.identifier == notice.identifier }
            shown.append(AppNoticeFold.Delivered(
                identifier: notice.identifier, thread: notice.thread, ids: notice.ids, isLocal: true, title: notice.title, body: notice.body, date: today
            ))
        }

        func delivered() async -> [AppNoticeFold.Delivered] {
            shown
        }

        func remove(_ identifiers: [String]) {
            removed += identifiers
            shown.removeAll { identifiers.contains($0.identifier) }
        }
    }

    let thread = "me@example.org|ann@example.org"
    /// the notices under test, held for the test: their events task holds them weakly
    var notices: LocalNotices?

    struct Started {
        let notices: LocalNotices
        let center: FakeCenter
        let transport: FakeTransport
    }

    func launch(mirror: AppMuteMirror = AppMuteMirror()) async throws -> Started {
        let (runtime, transport) = try await makeRuntime()
        let notices = LocalNotices()
        let center = FakeCenter()
        notices.center = center
        notices.mutes = { mirror }
        // each as it comes; the gathering has tests of its own
        notices.burst = .zero
        notices.start(runtime: runtime)
        await settle()
        return Started(notices: notices, center: center, transport: transport)
    }

    func start(mirror: AppMuteMirror = AppMuteMirror()) async throws -> (FakeCenter, FakeTransport) {
        let started = try await launch(mirror: mirror)
        notices = started.notices
        return (started.center, started.transport)
    }

    func notify(_ transport: FakeTransport, jid: String = "ann@example.org", _ extra: TackyArgs = [:]) {
        var args: TackyArgs = [
            "acc": "me@example.org", "jid": .string(jid), "body": "hi there", "nick": "Ann", "unread": 1,
            "timestamp": 1_780_000_000_000_000, "id": "m1", "server_id": "a1", "message_id": "r1"
        ]
        args.merge(extra) { _, new in new }
        transport.emit("notify", "Notify", args)
    }

    // MARK: Notify

    func testAReadMessageEditedSinceIsToldWithoutASound() async throws {
        let (center, transport) = try await start()
        notify(transport, ["edited": true, "quiet": true, "mention": true, "body": "it is not"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "Edited: it is not")
        XCTAssertEqual(center.posted.first?.sound, false, "libtacky sends it as a mention, which would ring")
    }

    func testASpoilerIsToldByItsHint() async throws {
        let (center, transport) = try await start()
        notify(transport, ["spoiler": true, "body": "Kompot"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "Spoiler: Kompot")
    }

    func testASpoilerWithoutAHintIsToldAsASpoiler() async throws {
        let (center, transport) = try await start()
        notify(transport, ["spoiler": true, "body": "Spoiler"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "Spoiler")
        notify(transport, ["spoiler": true, "body": "", "id": "m2", "server_id": "a2"])
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.last?.body, "Spoiler")
    }

    func testANotifyPostsOneNoticeInTheChatsThread() async throws {
        let (center, transport) = try await start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "ann@example.org", "kind": "chat", "name": "Ann Lee", "source": "roster"]])
        notify(transport)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        let notice = try XCTUnwrap(center.posted.first)
        XCTAssertEqual(notice.thread, thread)
        XCTAssertEqual(notice.identifier, "local|" + thread)
        XCTAssertEqual(notice.title, "Ann Lee", "the chat's name, as the list shows it")
        XCTAssertEqual(notice.body, "hi there")
        XCTAssertTrue(notice.sound)
        XCTAssertEqual(notice.ids, ["m1", "a1"])
    }

    func testARoomsNoticeIsNickOverTheRoom() async throws {
        let (center, transport) = try await start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        notify(transport, jid: "den@rooms.example.org", ["nick": "bob"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "bob · Den")
        XCTAssertEqual(center.posted.first?.thread, "me@example.org|den@rooms.example.org")
    }

    func testARoomsPrivateMessageIsNickOverTheRoomInAThreadOfItsOwn() async throws {
        let (center, transport) = try await start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        notify(transport, jid: "den@rooms.example.org/Bob", ["nick": "Bob"])
        transport.emit("notify", "Sealed", ["acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "pm", "nick": "Bob", "encrypted": false, "silent": false, "timestamp": 1_780_000_000_000_001])
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.map(\.title), ["Bob · Den", "Bob · Den"])
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|den@rooms.example.org/Bob", "me@example.org|den@rooms.example.org/Bob"])
    }

    func testTwoNicksThatDifferByCaseHaveANoticeEach() async throws {
        let (center, transport) = try await start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        notify(transport, jid: "den@rooms.example.org/Bob", ["nick": "Bob"])
        notify(transport, jid: "den@rooms.example.org/bob", ["nick": "bob", "id": "m2", "server_id": "a2"])
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.shown.map(\.title), ["Bob · Den", "bob · Den"], "neither takes the other's away")
    }

    func testAPrivateMessageReadElsewhereWhileLockedTakesItsNoticeAway() async throws {
        let (center, transport) = try await start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        transport.emit("notify", "Sealed", ["acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "pm", "nick": "Bob", "encrypted": false, "silent": false, "timestamp": 2])
        await waitUntil { await MainActor.run { center.shown.count == 1 } }
        // the call tier names the room alone
        transport.emit("notify", "SealedRead", ["acc": "me@example.org", "chat": "den@rooms.example.org", "timestamp": 3])
        await waitUntil { await MainActor.run { center.shown.isEmpty } }
    }

    func testSomeoneHiddenInTheRoomIsNotToldOfAMentionNeither() async throws {
        let (center, transport) = try await start()
        var asked: [String] = []
        notices?.hides = { acc, room, nick, occupantID in
            asked.append("\(acc) \(room) \(nick) \(occupantID)")
            return nick == "bob"
        }
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "den@rooms.example.org?join", "message": [
            "id": "r1", "jid": "den@rooms.example.org?join", "from_jid": "den@rooms.example.org/bob", "is_outgoing": false, "occupant_id": "o1",
            "timestamp": 1_780_000_000_000_000
        ]])
        notify(transport, jid: "den@rooms.example.org", ["nick": "bob", "mention": true])
        notify(transport, jid: "den@rooms.example.org", ["nick": "ann", "id": "m2", "server_id": "a2", "timestamp": 1_780_000_000_000_001])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.map(\.title), ["ann · Den"])
        XCTAssertEqual(asked, ["me@example.org den@rooms.example.org bob o1", "me@example.org den@rooms.example.org ann "])
    }

    func testAHiddenSenderIsWhoeverHoldsTheNickNowByTheirOccupantID() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "occupants"):
                transport.answer(token, [["nick": "bob", "occupant_id": "o1"], ["nick": "ann", "occupant_id": "o2", "jid": "Ann@example.org/pc"]])

            default: transport.answer(token, "")
            }
        }
        let room = "den@rooms.example.org"
        let hides = { (nick: String, id: String) in
            await ChatHiddenSenders.hidesSender(api: api, acc: "me@example.org", room: room, nick: nick, occupantID: id)
        }
        let nothingHidden = await hides("bob", "")
        XCTAssertFalse(nothingHidden)
        XCTAssertTrue(transport.calls("muc", "occupants").isEmpty, "a room with nobody hidden asks nothing")
        api.sync.take("me@example.org", "hide/den@rooms.example.org/occ:o1", TackySyncCache.Value(value: #"{"nick":"carl"}"#, ts: 1))
        api.sync.take("me@example.org", "hide/den@rooms.example.org/jid:ann@example.org", TackySyncCache.Value(value: #"{"nick":"ann"}"#, ts: 1))
        api.sync.take("me@example.org", "hide/den@rooms.example.org/nick:dan", TackySyncCache.Value(value: #"{"nick":"dan"}"#, ts: 1))
        let bob = await hides("bob", "")
        let ann = await hides("ann", "")
        let dan = await hides("dan", "")
        let eve = await hides("eve", "")
        XCTAssertTrue(bob, "by the occupant id, whatever nick it was hidden under")
        XCTAssertTrue(ann, "by the real JID the room shows")
        XCTAssertTrue(dan, "by the nick, for one the room names by nothing else")
        XCTAssertFalse(eve)
        let renamed = await hides("eve", "o1")
        XCTAssertTrue(renamed, "by the id the message came with, whoever holds the nick")
    }

    func testAQuietMessageHasNoSoundUnlessItMentionsUs() async throws {
        let (center, transport) = try await start()
        notify(transport, ["silent": true])
        notify(transport, ["quiet": true, "id": "m2", "server_id": "a2", "timestamp": 1_780_000_000_000_001])
        notify(transport, ["quiet": true, "mention": true, "id": "m3", "server_id": "a3", "timestamp": 1_780_000_000_000_002])
        await waitUntil { await MainActor.run { center.posted.count == 3 } }
        XCTAssertEqual(center.posted.map(\.sound), [false, false, true])
    }

    func testAMutedChatPostsNothing() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "ann@example.org", until: "never")
        let (center, transport) = try await start(mirror: mirror)
        notify(transport)
        await settle()
        XCTAssertTrue(center.posted.isEmpty)
    }

    func testAMentionGetsThroughARoomOnMentionsOnly() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "den@rooms.example.org", until: "never", mentions: true)
        let (center, transport) = try await start(mirror: mirror)
        notify(transport, jid: "den@rooms.example.org?join", ["nick": "bob"])
        notify(transport, jid: "den@rooms.example.org?join", ["nick": "bob", "mention": true, "id": "m2"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        await settle()
        XCTAssertEqual(center.posted.count, 1)
        XCTAssertEqual(center.posted.first?.ids, ["m2", "a1"])
    }

    func testMuteAllPostsNothing() async throws {
        var mirror = AppMuteMirror()
        mirror.setAll(seconds: nil, on: true)
        let (center, transport) = try await start(mirror: mirror)
        notify(transport)
        transport.emit("notify", "MissedCall", ["acc": "me@example.org", "jid": "ann@example.org", "sid": "s1", "reason": "timeout", "timestamp": 1, "video": false])
        await settle()
        XCTAssertTrue(center.posted.isEmpty)
    }

    // MARK: One notice per chat

    func testANewerMessageReplacesTheChatsNotice() async throws {
        let (center, transport) = try await start()
        notify(transport)
        notify(transport, ["body": "and again", "id": "m2", "server_id": "a2", "timestamp": 1_780_000_005_000_000])
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.shown.count, 1)
        XCTAssertEqual(center.shown.first?.body, "and again")
        XCTAssertTrue(center.posted.allSatisfy(\.sound))
    }

    func testAMessageAPushToldOfReplacesThePushWithoutASound() async throws {
        let (center, transport) = try await start()
        // the push of the same message, delivered as iOS names it
        center.shown = [AppNoticeFold.Delivered(identifier: "q3Jx0Lw2c9yTgk1vR8mN5A", thread: thread, ids: ["m1", "a1"], isLocal: false)]
        notify(transport)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.removed, ["q3Jx0Lw2c9yTgk1vR8mN5A"])
        XCTAssertEqual(center.shown.map(\.identifier), ["local|" + thread], "one notice for the message")
        XCTAssertFalse(center.posted[0].sound, "it rang once already")
    }

    func testAPushOfTheSameMessageKeepsTheAppsWords() {
        let local = AppNoticeFold.Delivered(identifier: "local|" + thread, thread: thread, ids: ["m1", "a1"], isLocal: true, title: "Ann", body: "hi there")
        let other = AppNoticeFold.Delivered(identifier: "x", thread: "me@example.org|bob@example.org", ids: ["m1"], isLocal: true)
        let same = AppNoticeFold.fold(thread: thread, ids: ["m1", "a1"], delivered: [local, other])
        XCTAssertEqual(same.remove, ["local|" + thread], "the other chat's stays")
        XCTAssertEqual(same.told, local)
        let newer = AppNoticeFold.fold(thread: thread, ids: ["m2"], delivered: [local, other])
        XCTAssertEqual(newer.remove, ["local|" + thread])
        XCTAssertNil(newer.told)
    }

    func testASummaryCarriesTheMessagesIDs() throws {
        let payload = try AppPushPayload(json: Data(
            #"{"v":2,"kind":"message","account":"me@example.org","chat":"ann@example.org","count":1,"id":"m1","archive_id":"a1"}"#.utf8
        ))
        guard case .summary(let summary) = payload else { return XCTFail("not a summary") }
        XCTAssertEqual(summary.ids, ["m1", "a1"])
    }

    // MARK: Withdrawal

    func testASealedReadWithdrawsTheChatsNotices() async throws {
        let (center, transport) = try await start()
        notify(transport)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        transport.emit("notify", "SealedRead", ["acc": "me@example.org", "chat": "ann@example.org", "timestamp": 1])
        await waitUntil { await MainActor.run { center.shown.isEmpty } }
        XCTAssertEqual(center.removed, ["local|" + thread])
    }

    func testSealedMessagesCountUntilTheChatIsRead() async throws {
        let (center, transport) = try await start()
        var sealed: TackyArgs = ["acc": "me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": true, "silent": false, "timestamp": 1]
        transport.emit("notify", "Sealed", sealed)
        sealed["timestamp"] = 2
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.last?.body, AppPushTitle.body(count: 2))
        XCTAssertEqual(center.posted.last?.title, "ann")
        transport.emit("message", "OwnRead", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": 2])
        sealed["timestamp"] = 3
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 3 } }
        XCTAssertEqual(center.posted.last?.body, AppPushTitle.body(count: 1))
    }

    // MARK: Looking

    func testAChatOnScreenIsShownOnlyWithTheAppInFront() async throws {
        let (runtime, transport) = try await makeRuntime()
        let looking = ChatLooking()
        looking.start(runtime: runtime)
        let owner = try BareJID("me@example.org")
        looking.opened(account: owner, chat: "ann@example.org")
        await settle()
        XCTAssertTrue(transport.calls("chats", "show").isEmpty, "not with the app away")
        looking.setInFront(true)
        await waitUntil { transport.calls("chats", "show").count == 1 }
        XCTAssertEqual(transport.last("chats", "show")?.args["jid"].stringValue, "ann@example.org")
        XCTAssertTrue(looking.isLooking(thread: thread))
        looking.setInFront(false)
        await waitUntil { transport.calls("chats", "hide").count == 1 }
        XCTAssertFalse(looking.isLooking(thread: thread))
        looking.setInFront(true)
        looking.closed(account: owner, chat: "ann@example.org")
        await waitUntil { transport.calls("chats", "hide").count == 2 }
        XCTAssertEqual(transport.calls("chats", "show").count, 2)
    }
}

extension LocalNoticesTests {
    func testAPrivateMessageRightAfterANickChangeIsAskedAboutByItsOccupantID() async throws {
        let (center, transport) = try await start()
        var asked: [String] = []
        notices?.blocks = { _, chat, occupantID in
            asked.append("\(chat) \(occupantID)")
            return occupantID == "o1"
        }
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den"]])
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "den@rooms.example.org/rob", "message": [
            "id": "r1", "jid": "den@rooms.example.org/rob", "from_jid": "den@rooms.example.org/robert", "is_outgoing": false,
            "occupant_id": "o1", "timestamp": 1_780_000_000_000_000
        ]])
        notify(transport, jid: "den@rooms.example.org/robert", ["nick": "robert", "message_id": ""])
        notify(transport, ["id": "m2", "server_id": "a2"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.map(\.title), ["Ann (ann@example.org)"])
        XCTAssertEqual(asked, ["den@rooms.example.org/robert o1"])
    }
}

// MARK: - Missed calls

extension LocalNoticesTests {
    func testAMissedCallIsTold() async throws {
        let (center, transport) = try await start()
        transport.emit("notify", "MissedCall", ["acc": "me@example.org", "jid": "ann@example.org", "sid": "s1", "reason": "timeout", "timestamp": 1, "video": true])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.identifier, "call|me@example.org|ann@example.org|s1")
        XCTAssertEqual(center.posted.first?.thread, thread)
        XCTAssertEqual(center.posted.first?.body, String(localized: "Calls.row.missedVideo", defaultValue: "Missed video call"))
    }

    func testACallersSidReplacesNoOtherChatsCallNotice() async throws {
        let (center, transport) = try await start()
        for (acc, jid) in [("me@example.org", "ann@example.org"), ("me@example.org", "eve@example.org"), ("two@example.org", "ann@example.org")] {
            transport.emit("notify", "MissedCall", ["acc": .string(acc), "jid": .string(jid), "sid": "s1", "reason": "timeout", "timestamp": 1, "video": false])
        }
        await waitUntil { await MainActor.run { center.posted.count == 3 } }
        XCTAssertEqual(center.shown.count, 3)
    }
}

// MARK: Secret chats
extension LocalNoticesTests {
    private var secretThread: String { "me@example.org|ann@example.org/Phone" }

    private func secretRow(_ transport: FakeTransport, _ state: String) {
        transport.emit("chatlist", "Item", [
            "acc": "me@example.org",
            "item": ["jid": "ann@example.org/Phone", "kind": "secret", "peer": "ann@example.org", "name": "Ann", "otr_state": .string(state)]
        ])
    }

    func testASecretChatsNoticeNamesNobody() async throws {
        let (center, transport) = try await start()
        secretRow(transport, "encrypted")
        notify(transport, jid: "ann@example.org/Phone")
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "Secret chat")
        XCTAssertEqual(center.posted.first?.body, "Secret message", "never the words, whatever the event carries")
        XCTAssertEqual(center.posted.first?.thread, secretThread, "a tap opens the secret chat, not the contact's")
    }

    func testARequestIsToldUntilItIsAnswered() async throws {
        let (center, transport) = try await start()
        transport.emit("otr", "Request", ["acc": "me@example.org", "jid": "ann@example.org/Phone", "name": "Ann"])
        secretRow(transport, "pending")
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "Secret chat")
        XCTAssertEqual(center.posted.first?.body, "Someone asks for a secret chat")
        XCTAssertEqual(center.posted.first?.thread, secretThread)
        secretRow(transport, "encrypted")
        await waitUntil { await MainActor.run { center.shown.isEmpty } }
        XCTAssertEqual(center.shown, [])
    }

    func testADeclinedRequestTakesItsNoticeAway() async throws {
        let (center, transport) = try await start()
        transport.emit("otr", "Request", ["acc": "me@example.org", "jid": "ann@example.org/Phone", "name": "Ann"])
        secretRow(transport, "pending")
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        transport.emit("chatlist", "Remove", ["acc": "me@example.org", "jid": "ann@example.org/Phone"])
        await waitUntil { await MainActor.run { center.shown.isEmpty } }
        XCTAssertEqual(center.shown, [])
    }

    func testAContactMutedAsksWithoutANotice() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "ann@example.org", until: "never")
        let (center, transport) = try await start(mirror: mirror)
        transport.emit("otr", "Request", ["acc": "me@example.org", "jid": "ann@example.org/Phone", "name": "Ann"])
        notify(transport, jid: "bob@example.org")
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|bob@example.org"])
    }

    func testASecretNoticeTakesThePlaceOfThePushThatNamedNoChat() async throws {
        let (center, transport) = try await start()
        center.shown = [AppNoticeFold.Delivered(identifier: "p1", thread: AppPushThread.senderless(account: "me@example.org"), ids: [], isLocal: false)]
        transport.emit("otr", "Request", ["acc": "me@example.org", "jid": "ann@example.org/Phone", "name": "Ann"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.removed, ["p1"])
        XCTAssertEqual(center.posted.first?.title, "Secret chat")
        XCTAssertEqual(center.posted.first?.body, "Someone asks for a secret chat")
    }

    private func secretChatOnScreen() throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { _ in .null }
        let env = AppEnvironment.makeForTesting(transport: transport)
        env.chatLooking.opened(account: try BareJID("me@example.org"), chat: "ann@example.org/Phone")
        return env
    }

    func testARequestInTheOpenSecretChatIsLookedAtAfterALaunchToo() async throws {
        let env = try secretChatOnScreen()
        await env.handleScenePhase(.active)
        await env.handleScenePhase(.inactive, atLaunch: true)
        XCTAssertTrue(env.chatLooking.isLooking(thread: secretThread), "the launch ends with the phase it began in")
        XCTAssertFalse(env.chatLooking.isLooking(thread: thread), "the contact's own chat is another")
        await env.handleScenePhase(.inactive)
        XCTAssertFalse(env.chatLooking.isLooking(thread: secretThread))
    }

    func testASceneThatNeverChangedIsAsTheLaunchDrewIt() async throws {
        let env = try secretChatOnScreen()
        await env.handleScenePhase(.active, atLaunch: true)
        XCTAssertTrue(env.chatLooking.isLooking(thread: secretThread))
    }
}

// MARK: Beside a push that named no chat
extension LocalNoticesTests {
    func testANoticeByNameTakesTheAccountsSenderlessOneAwayAndRings() async throws {
        let (center, transport) = try await start()
        center.shown = [
            AppNoticeFold.Delivered(identifier: "p1", thread: AppPushThread.senderless(account: "me@example.org"), ids: [], isLocal: false),
            AppNoticeFold.Delivered(identifier: "p2", thread: AppPushThread.senderless(account: "other@example.org"), ids: [], isLocal: false)
        ]
        notify(transport)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.removed, ["p1"])
        XCTAssertTrue(center.posted[0].sound)
    }

    func testAMutedChatsMessageLeavesTheSenderlessNotice() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "ann@example.org", until: "never")
        let (center, transport) = try await start(mirror: mirror)
        center.shown = [AppNoticeFold.Delivered(identifier: "p1", thread: AppPushThread.senderless(account: "me@example.org"), ids: [], isLocal: false)]
        notify(transport)
        await settle()
        XCTAssertTrue(center.posted.isEmpty)
        XCTAssertTrue(center.removed.isEmpty)
    }
}

/// what libtacky 1.5 tells of a message beyond who wrote
extension LocalNoticesTests {
    func testASealedRoomMessageAlertsOnlyOnEveryMessage() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "den@rooms.example.org", until: "never", mentions: true)
        let started = try await launch(mirror: mirror)
        let notices = started.notices
        let center = started.center
        let transport = started.transport
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den", "nick": "me"]])
        let sealedRoom: TackyArgs = [
            "acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false,
            "timestamp": 1
        ]
        transport.emit("notify", "Sealed", sealedRoom)
        await settle()
        XCTAssertTrue(center.posted.isEmpty, "a room on mentions only stays quiet for a message that names nobody")
        var named = sealedRoom
        named["mention"] = true
        transport.emit("notify", "Sealed", named)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "bob · Den", "one that names us gets through, as libtacky 1.5 tells it")
        var off = AppMuteMirror()
        off.set(account: "me@example.org", jid: "den@rooms.example.org", until: "never", mentions: false)
        notices.mutes = { off }
        transport.emit("notify", "Sealed", named)
        await settle()
        XCTAssertEqual(center.posted.count, 1, "not through a room switched off")
        notices.mutes = { AppMuteMirror() }
        transport.emit("notify", "Sealed", ["acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false, "timestamp": 2])
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.last?.title, "bob · Den")
    }

    /// a push woke the app and the chat list has not been read: the mirror, written by the launch before, knows the room
    func testASealedRoomMessageIsToldBeforeTheChatListIsRead() async throws {
        var mirror = AppMuteMirror()
        mirror.setRooms(account: "me@example.org", ["den@rooms.example.org"])
        let started = try await launch(mirror: mirror)
        let center = started.center
        let transport = started.transport
        transport.emit("notify", "Sealed", [
            "acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false,
            "timestamp": 1
        ])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "bob · den")
        transport.emit("notify", "Sealed", [
            "acc": "me@example.org", "chat": "other@rooms.example.org", "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false,
            "timestamp": 2
        ])
        await settle()
        XCTAssertEqual(center.posted.count, 1, "a room nobody here knows is not told of")
    }

    func testAFileWithNoCaptionIsToldByItsKind() async throws {
        let (center, transport) = try await start()
        let told: [(TackyArgs, String)] = [
            (["file_kind": "picture"], "Picture"),
            (["file_kind": "voice", "file_duration": 12_400], "Voice message, 0:12"),
            (["file_kind": "voice", "file_duration": 300], "Voice message, 0:01"),
            (["file_kind": "voice"], "Voice message"),
            (["file_kind": "video", "file_duration": 3_725_000], "Video, 1:02:05"),
            (["file_kind": "audio", "file_duration": 12_000], "Audio"),
            (["file_kind": "file"], "File"),
            (["file_kind": "hologram"], "1 new message"),
            ([:], "1 new message"),
            (["file_kind": "voice", "file_duration": 12_000, "body": "listen"], "listen"),
            (["file_kind": "picture", "edited": true], "Edited: Picture")
        ]
        for (index, (extra, words)) in told.enumerated() {
            notify(transport, ["body": "", "id": .string("f\(index)"), "server_id": ""].merging(extra) { _, new in new })
            await waitUntil { await MainActor.run { center.posted.count == index + 1 } }
            XCTAssertEqual(center.posted.last?.body, words)
        }
    }

    func testAFileIsToldInTheChatListsWordsWhereItsRowCameFirst() async throws {
        let (center, transport) = try await start()
        let files: [(JSONValue, String)] = [
            (["type": "file", "name": "plan\u{202E}.pdf"], "plan.pdf"),
            (["type": "video", "kind": "video_note", "duration": 7000], "Video message, 0:07"),
            (["type": "video", "kind": "animation", "duration": 7000], "GIF"),
            (["type": "audio", "kind": "voice", "duration": 65_000], "Voice message, 1:05")
        ]
        for (index, (file, words)) in files.enumerated() {
            let stamp = JSONValue(1_780_000_000_000_000 + index)
            transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": [
                "id": "r1", "jid": "ann@example.org", "from_jid": "ann@example.org", "is_outgoing": false, "timestamp": stamp,
                "content": ["type": "media", "attachments": [file]]
            ]])
            notify(transport, ["body": "", "file_kind": "file", "timestamp": stamp, "id": .string("f\(index)"), "server_id": ""])
            await waitUntil { await MainActor.run { center.posted.count == index + 1 } }
            XCTAssertEqual(center.posted.last?.body, words)
        }
    }

    func testATelegramSecretChatsFileIsNotNamed() async throws {
        let (center, transport) = try await start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "ann@example.org", "kind": "mtproto", "name": "Ann"]])
        notify(transport, ["body": "", "file_kind": "picture"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "1 new message")
    }

    func testASealedFileIsNotNamed() async throws {
        let (center, transport) = try await start()
        transport.emit("notify", "Sealed", [
            "acc": "me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": false, "silent": false, "timestamp": 1,
            "file_kind": "voice", "file_duration": 12_000
        ])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "1 new message", "the messages are closed: who wrote, not what")
    }

    func testAMessageThisDeviceCannotReadIsToldInTheAppsWords() async throws {
        let (center, transport) = try await start()
        notify(transport, ["unreadable": "not_for_us", "body": "This message was not encrypted for this device."])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "Encrypted message this device can't read")
    }

    func testAMessageRefusedForItsSendersNewKeySaysSo() async throws {
        let (center, transport) = try await start()
        notify(transport, ["unreadable": "key_changed", "body": "[OMEMO] Sender's identity key changed - possible MITM"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, TackyMessage.keyChangedWords)
        XCTAssertEqual(center.posted.first?.sound, true)
    }

    func testAMessageTooLargeToReadIsToldInTheAppsWords() async throws {
        let (center, transport) = try await start()
        notify(transport, ["body": "[A message here was too large to be read.]"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "Message too large to show")
    }

    func testAMessageThatDidNotOpenIsToldInTheAppsWords() async throws {
        let (center, transport) = try await start()
        notify(transport, ["body": "[OMEMO] Could not decrypt message: no key for this device yet"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.body, "Message not opened: its key didn’t come. Ask them to send it again")
    }

    func testASealedMessageWithNoKeyForThisDeviceIsCountedWithoutASecondAlert() async throws {
        let (center, transport) = try await start()
        var sealed: TackyArgs = [
            "acc": "me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": true, "silent": false, "timestamp": 1,
            "unreadable": "not_for_us"
        ]
        transport.emit("notify", "Sealed", sealed)
        sealed["quiet"] = true
        sealed["timestamp"] = 2
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.map(\.sound), [true, false])
        XCTAssertEqual(center.posted.last?.body, AppPushTitle.body(count: 2))
    }

    func testASealedMessageOfSomeoneNotListedIsUnderTheNameItCarries() async throws {
        let (center, transport) = try await start()
        var sealed: TackyArgs = [
            "acc": "me@example.org", "chat": "1332845929@telegram.example.org", "kind": "chat", "encrypted": false, "silent": false,
            "timestamp": 1, "name": " Bob\u{202E} Stone "
        ]
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "Bob Stone (1332845929@telegram.example.org)", "nobody vouched for it: with the address")
        transport.emit("chatlist", "Item", [
            "acc": "me@example.org", "item": ["jid": "1332845929@telegram.example.org", "kind": "chat", "name": "Robert", "source": "roster"]
        ])
        sealed["timestamp"] = 2
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.last?.title, "Robert", "the list's own name stands")
    }

    func testAMessageJudgedIsRememberedForAWhile() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "ann@example.org", until: "never", mentions: false)
        let started = try await launch(mirror: mirror)
        let notices = started.notices
        var clock = ContinuousClock.now
        notices.now = { clock }
        XCTAssertFalse(notices.judgedLately(account: "me@example.org"))
        started.transport.emit("notify", "Sealed", [
            "acc": "Me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": true, "silent": false, "timestamp": 1
        ])
        await waitUntil { await MainActor.run { notices.judgedLately(account: "me@example.org") } }
        XCTAssertTrue(started.center.posted.isEmpty, "left out for its mute, and judged all the same")
        XCTAssertFalse(notices.judgedLately(account: "other@example.org"))
        clock += PushWake.trail
        XCTAssertTrue(notices.judgedLately(account: "me@example.org"))
        clock += .seconds(1)
        XCTAssertFalse(notices.judgedLately(account: "me@example.org"))
    }
}

/// what the call tier's archive walk tells (libtacky 1.5), kept until the walk ends
extension LocalNoticesTests {
    private func walked(_ transport: FakeTransport, at seconds: Int = 1_780_000_000, chat: String = "ann@example.org", id: String = "1") {
        transport.emit("notify", "Sealed", [
            "acc": "me@example.org", "chat": .string(chat), "kind": "chat", "encrypted": true, "silent": false,
            "timestamp": .number(Double(seconds) * 1_000_000), "id": .string("m\(id)"), "server_id": .string("a\(id)")
        ])
    }

    func testAWalksMessagesAreToldOnceWhenItEnds() async throws {
        let (center, transport) = try await start()
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        walked(transport)
        walked(transport, at: 1_780_000_060)
        await settle()
        XCTAssertTrue(center.posted.isEmpty, "a later page may show the chat read")
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 2])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted[0].body, AppPushTitle.body(count: 2))
        XCTAssertTrue(center.posted[0].sound)
        // a message that comes live afterwards is told as it comes
        walked(transport, at: 1_780_000_120, id: "2")
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
    }

    func testAWalksMessageOfAChatReadOnAnotherDeviceIsNotTold() async throws {
        let (center, transport) = try await start()
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        walked(transport)
        walked(transport, chat: "bob@example.org")
        transport.emit("notify", "SealedRead", ["acc": "me@example.org", "chat": "ann@example.org", "timestamp": 2])
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 2])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        await settle()
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|bob@example.org"], "the chat read elsewhere neither rings nor shows")
    }

    func testAWalksMessageAPushNamedAlreadyLeavesThePushsNotice() async throws {
        let (center, transport) = try await start()
        let pushed = Date(timeIntervalSince1970: 1_780_000_061)
        center.shown = [
            // the push of a newer message of the chat replaced the one of this message: the ids are not this one's
            AppNoticeFold.Delivered(identifier: "q3Jx0Lw2c9yTgk1vR8mN5A", thread: thread, ids: ["m9", "a9"], isLocal: false, date: pushed),
            AppNoticeFold.Delivered(identifier: "old", thread: "me@example.org|bob@example.org", ids: ["m0"], isLocal: false, date: pushed)
        ]
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        walked(transport)
        walked(transport, at: 1_780_000_060)
        // one that came well after bob's last push: the server pushed none for it
        walked(transport, at: 1_780_000_300, chat: "bob@example.org")
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 3])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        await settle()
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|bob@example.org"])
        XCTAssertEqual(center.removed, ["old"], "ann's notice stays as the push put it")
        XCTAssertTrue(center.shown.contains { $0.identifier == "q3Jx0Lw2c9yTgk1vR8mN5A" })
    }

    func testAWalkADropCutOffTellsWhatItHeld() async throws {
        let (center, transport) = try await start()
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        walked(transport)
        await settle()
        XCTAssertTrue(center.posted.isEmpty)
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "disconnected"])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertTrue(center.posted[0].sound)
    }

    func testAChatsOwnCatchUpHoldsNothing() async throws {
        let (center, transport) = try await start()
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": "room@conference.example.org"])
        walked(transport)
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
    }
}
