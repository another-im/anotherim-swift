import Foundation
import XCTest
@testable import AnotherIM

/// The live session's notices (LocalNotices) and the chats on screen
/// (ChatLooking), over the fake transport; and how a push and the app's own
/// notice of one chat replace each other (AppNoticeFold).
@MainActor
final class LocalNoticesTests: XCTestCase {
    private final class FakeCenter: LocalNoticeCenter {
        var posted: [LocalNotice] = []
        var shown: [AppNoticeFold.Delivered] = []
        var removed: [String] = []

        func post(_ notice: LocalNotice) async {
            posted.append(notice)
            shown.removeAll { $0.identifier == notice.identifier }
            shown.append(AppNoticeFold.Delivered(
                identifier: notice.identifier, thread: notice.thread, ids: notice.ids, isLocal: true, title: notice.title, body: notice.body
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

    private let thread = "me@example.org|ann@example.org"
    /// the notices under test, held for the test: their events task holds them weakly
    private var notices: LocalNotices?

    private struct Started {
        let notices: LocalNotices
        let center: FakeCenter
        let transport: FakeTransport
    }

    private func launch(mirror: AppMuteMirror = AppMuteMirror()) async throws -> Started {
        let (runtime, transport) = try await makeRuntime()
        let notices = LocalNotices()
        let center = FakeCenter()
        notices.center = center
        notices.mutes = { mirror }
        notices.start(runtime: runtime)
        await settle()
        return Started(notices: notices, center: center, transport: transport)
    }

    private func start(mirror: AppMuteMirror = AppMuteMirror()) async throws -> (FakeCenter, FakeTransport) {
        let started = try await launch(mirror: mirror)
        notices = started.notices
        return (started.center, started.transport)
    }

    private func notify(_ transport: FakeTransport, jid: String = "ann@example.org", _ extra: TackyArgs = [:]) {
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
        transport.emit("notify", "Sealed", ["acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "pm", "nick": "Bob", "encrypted": false, "silent": false, "timestamp": 2])
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.map(\.title), ["Bob · Den", "Bob · Den"])
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|den@rooms.example.org/bob", "me@example.org|den@rooms.example.org/bob"])
    }

    func testAQuietMessageHasNoSoundUnlessItMentionsUs() async throws {
        let (center, transport) = try await start()
        notify(transport, ["silent": true])
        notify(transport, ["quiet": true, "id": "m2", "server_id": "a2"])
        notify(transport, ["quiet": true, "mention": true, "id": "m3", "server_id": "a3"])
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
        notify(transport, ["body": "and again", "id": "m2", "server_id": "a2"])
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
        let sealed: TackyArgs = ["acc": "me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": true, "silent": false, "timestamp": 1]
        transport.emit("notify", "Sealed", sealed)
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        XCTAssertEqual(center.posted.last?.body, AppPushTitle.body(count: 2))
        XCTAssertEqual(center.posted.last?.title, "ann")
        transport.emit("message", "OwnRead", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": 2])
        transport.emit("notify", "Sealed", sealed)
        await waitUntil { await MainActor.run { center.posted.count == 3 } }
        XCTAssertEqual(center.posted.last?.body, AppPushTitle.body(count: 1))
    }

    func testASealedRoomMessageAlertsOnlyOnEveryMessage() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "den@rooms.example.org", until: "never", mentions: true)
        let started = try await launch(mirror: mirror)
        let notices = started.notices
        let center = started.center
        let transport = started.transport
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "den@rooms.example.org?join", "kind": "muc", "name": "Den", "nick": "me"]])
        transport.emit("notify", "Sealed", ["acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false, "timestamp": 1])
        await settle()
        XCTAssertTrue(center.posted.isEmpty, "a room on mentions only stays quiet: a sealed message says no mention")
        notices.mutes = { AppMuteMirror() }
        transport.emit("notify", "Sealed", ["acc": "me@example.org", "chat": "den@rooms.example.org", "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false, "timestamp": 2])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.title, "bob · Den")
    }

    func testAMissedCallIsTold() async throws {
        let (center, transport) = try await start()
        transport.emit("notify", "MissedCall", ["acc": "me@example.org", "jid": "ann@example.org", "sid": "s1", "reason": "timeout", "timestamp": 1, "video": true])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.identifier, "call|s1")
        XCTAssertEqual(center.posted.first?.thread, thread)
        XCTAssertEqual(center.posted.first?.body, String(localized: "Calls.row.missedVideo", defaultValue: "Missed video call"))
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
