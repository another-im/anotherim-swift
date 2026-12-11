@testable import AnotherIM
import XCTest

@MainActor
final class ChatDisappearingTests: XCTestCase {
    private static let account = "me@example.org"
    private static let chat = "bob@example.org"

    private func changed(_ seconds: Int, jid: String = chat) -> XMPPEvent {
        XMPPEvent(TackyEvent(
            module: "ephemeral", name: "<TimerChanged>",
            args: ["acc": .string(Self.account), "jid": .string(jid), "seconds": .number(Double(seconds)), "by": "bob@example.org"]
        ))
    }

    func testTheTimerIsReadFollowsTimerChangedAndARefusedOneIsPutBack() async throws {
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("ephemeral", "get_timer"): transport.answer(token, 86_400)
            case ("ephemeral", "set_timer"): transport.fail(token, "not connected")
            default: transport.answer(token, "")
            }
        }
        let api = TackyAPI(backend: backend)
        let timer = ChatDisappearing(owner: try BareJID(Self.account), chat: Self.chat, api: { api })
        var errors: [String] = []
        timer.onError = { errors.append($0) }

        await timer.read()
        XCTAssertTrue(timer.isSupported)
        XCTAssertEqual(timer.seconds, 86_400)

        XCTAssertTrue(ChatDisappearing.wants(changed(300), owner: try BareJID(Self.account), chat: Self.chat))
        XCTAssertFalse(ChatDisappearing.wants(changed(300, jid: "eve@example.org"), owner: try BareJID(Self.account), chat: Self.chat))
        await timer.handle(changed(300))
        XCTAssertEqual(timer.seconds, 300)

        await timer.set(3600)
        XCTAssertEqual(transport.last("ephemeral", "set_timer")?.args["seconds"], 3600)
        XCTAssertEqual(timer.seconds, 300)
        XCTAssertEqual(errors, ["Could not set the timer: not connected"])
    }

    func testALibtackyWithoutTheModuleShowsNothing() async throws {
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            transport.fail(token, "not implemented: ephemeral get_timer (XEP-0466)")
        }
        let api = TackyAPI(backend: backend)
        let timer = ChatDisappearing(owner: try BareJID(Self.account), chat: Self.chat, api: { api })
        await timer.read()
        XCTAssertFalse(timer.isSupported)
        XCTAssertEqual(timer.seconds, 0)
    }

    func testWords() {
        XCTAssertEqual(DisappearingWords.label(0), "Off")
        XCTAssertEqual(DisappearingWords.label(300), "5 minutes")
        XCTAssertEqual(DisappearingWords.label(86_400), "1 day")
        XCTAssertEqual(DisappearingWords.label(2_419_200), "4 weeks")
        XCTAssertEqual(DisappearingWords.label(DisappearingWords.telegramMonth), "1 month")
        XCTAssertEqual(DisappearingWords.short(28_800), "8h")
        XCTAssertEqual(DisappearingWords.short(604_800), "1w")
    }

    func testTheNoticeNamesWhoSetIt() {
        func notice(_ content: JSONValue, outgoing: Bool = false) -> ChatNoticeItem {
            ChatNoticeItem(message: TackyMessage(["timestamp": 1, "is_outgoing": .bool(outgoing), "content": content]))
        }
        let theirs = notice(["type": "ephemeral_timer", "seconds": "86400", "by": "bob@example.org", "body": "x"])
        XCTAssertTrue(theirs.message.isNotice)
        XCTAssertEqual(theirs.text(peerName: "Bob"), "Bob set messages to disappear after 1 day")
        let mine = notice(["type": "ephemeral_timer", "seconds": "0", "by": "me@example.org", "own": true, "body": "x"], outgoing: true)
        XCTAssertTrue(mine.message.isNotice)
        XCTAssertEqual(mine.text(peerName: "Bob"), "You turned off disappearing messages")
        let room = notice(["type": "ephemeral_timer", "seconds": "300", "by": "room@conf.example.org/anna", "body": "x"])
        XCTAssertEqual(room.text(peerName: "Book Club"), "anna set messages to disappear after 5 minutes")
    }

    func testADisappearedMessageSaysSo() {
        let gone = TackyMessage(["timestamp": 1, "retracted": true, "ttl": 300, "content": ["type": "text", "body": ""]])
        XCTAssertEqual(gone.retractedWords, "Message disappeared")
        let deleted = TackyMessage(["timestamp": 2, "retracted": true, "content": ["type": "text", "body": ""]])
        XCTAssertEqual(deleted.retractedWords, String(localized: .chatMessageDeleted))
    }
}

extension ChatDisappearingTests {
    /// the timer read again or heard again as it was publishes nothing: every publish redraws the whole chat
    func testTheSameTimerAgainPublishesNothing() async throws {
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            transport.answer(token, 300)
        }
        let api = TackyAPI(backend: backend)
        let timer = ChatDisappearing(owner: try BareJID(Self.account), chat: Self.chat, api: { api })
        await timer.read()
        var published = 0
        let watch = timer.objectWillChange.sink { published += 1 }
        await timer.read()
        await timer.handle(changed(300))
        XCTAssertEqual(published, 0)
        await timer.handle(changed(600))
        XCTAssertEqual(published, 1)
        XCTAssertEqual(timer.seconds, 600)
        watch.cancel()
    }
}
