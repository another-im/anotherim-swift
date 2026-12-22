@testable import AnotherIM
import XCTest

/// libtacky 1.4: a read message a correction made unread again, on the row and in the chat's counts.
final class UnreadAgainWireTests: XCTestCase {
    func testTheRowAndTheChatCarryIt() {
        let row = TackyMessage(["id": "m1", "timestamp": 5, "body": "it is not", "edited": true, "unread_again": "changed"])
        XCTAssertTrue(row.unreadAgain)
        XCTAssertFalse(TackyMessage(["id": "m1", "timestamp": 5, "body": "it is"]).unreadAgain)
        XCTAssertNotEqual(row, TackyMessage(["id": "m1", "timestamp": 5, "body": "it is not", "edited": true]), "the mark going redraws the row")

        let chat = ChatEntry(["jid": "ann@example.org", "unread": 1, "unread_mentions": 1, "unread_again": 1])
        XCTAssertEqual(chat.unreadAgain, 1)
        XCTAssertEqual(chat.unreadMentions - chat.unreadAgain, 0, "no mention badge for an edit alone")
    }
}

/// "Mark as read" in the list reads every row unread again, one `mark_own_read` naming each, as the engine names them.
@MainActor
final class UnreadAgainMarkReadTests: XCTestCase {
    private final class Rows: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String]
        let reads: Bool

        init(_ ids: [String], reads: Bool = true) {
            self.ids = ids
            self.reads = reads
        }

        var oldest: String? { lock.withLock { ids.first } }

        func read(_ id: String) {
            guard reads else { return }
            lock.withLock { ids.removeAll { $0 == id } }
        }
    }

    private func markRead(_ rows: Rows, unread: Int) async throws -> FakeTransport {
        let transport = FakeTransport()
        transport.onSend = { [weak transport] frame in
            if frame.module == "message", frame.method == "mark_own_read" { rows.read(frame.args["id"].stringValue) }
            guard let transport, let token = frame.token else { return }
            guard frame.module == "message", frame.method == "own_read" else { return transport.answer(token, .null) }
            var reply: JSONValue = ["timestamp": 30, "unread": .number(Double(unread))]
            if let id = rows.oldest {
                reply = ["timestamp": 30, "unread": .number(Double(unread)), "unread_again_id": .string(id), "unread_again_ts": 10]
            }
            transport.answer(token, reply)
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let entry = ChatEntry([
            "jid": "ann@example.org", "unread": .number(Double(unread)), "unread_again": 2,
            "last_message": ["timestamp": 30, "id": "m3", "jid": "ann@example.org", "content": ["body": "it is"]]
        ])
        await ChatsListViewModel(appEnv: env).markRead(ChatListItem(owner: try BareJID("me@example.org"), entry: entry))
        return transport
    }

    private func named(_ transport: FakeTransport) -> [String] {
        transport.calls("message", "mark_own_read").map(\.args["id"].stringValue)
    }

    func testEveryRowUnreadAgainIsRead() async throws {
        let transport = try await markRead(Rows(["m1", "m2"]), unread: 3)
        XCTAssertEqual(named(transport), ["m3", "m1", "m2"], "the newest moves the read point, then each row unread again")
        XCTAssertEqual(transport.calls("message", "own_read").count, 3)
        XCTAssertEqual(transport.calls("message", "mark_displayed").count, 1)
    }

    func testOnlyRowsUnreadAgainLeaveTheReadPointAndThePeerAlone() async throws {
        let transport = try await markRead(Rows(["m1", "m2"]), unread: 2)
        XCTAssertEqual(named(transport), ["m1", "m2"])
        XCTAssertTrue(transport.calls("message", "mark_displayed").isEmpty)
    }

    func testARowThatStaysNamedEndsIt() async throws {
        let transport = try await markRead(Rows(["m1"], reads: false), unread: 2)
        XCTAssertEqual(named(transport), ["m1"])
        XCTAssertEqual(transport.calls("message", "own_read").count, 2)
    }
}
