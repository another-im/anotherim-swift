import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// What `chatlist get` answers, changed by the test; `hold` leaves the
/// request out for the test to answer (`FakeTransport.answer`/`fail`).
private final class ChatListServer: @unchecked Sendable {
    private let lock = NSLock()
    private var rowsValue: [JSONValue] = []
    private var holdValue = false

    var rows: [JSONValue] {
        get { lock.withLock { rowsValue } }
        set { lock.withLock { rowsValue = newValue } }
    }

    var hold: Bool {
        get { lock.withLock { holdValue } }
        set { lock.withLock { holdValue = newValue } }
    }
}

// The chat list never loses a chat (web's store, `#rowsIn`/`#takeChats`):
// a row is only dropped by `chatlist Remove`, an answer of `chatlist get`
// never undoes a row that landed while it was out, a failed or empty answer
// keeps the rows, and a burst of rows is one publish.
@MainActor
final class ChatsListViewModelTests: XCTestCase {
    private let account = "me@example.org"

    private func row(_ jid: String, activity: Int64 = 0, unread: Int = 0, text: String? = nil, name: String = "") -> JSONValue {
        var fields: TackyArgs = [
            "jid": .string(jid),
            "name": .string(name),
            "last_activity": .number(Double(activity)),
            "unread": .number(Double(unread))
        ]
        if let text {
            fields["last_message"] = ["timestamp": .number(Double(activity)), "jid": .string(jid), "content": ["body": .string(text)]]
        }
        return .object(fields)
    }

    private func model(_ server: ChatListServer) async throws -> (ChatsListViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "blocking list": return []
            case "chatlist get": return server.hold ? nil : .array(server.rows)
            case "nick get": return ""
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return (model, transport)
    }

    private func eventually(timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("the condition did not hold within \(timeout)", file: file, line: line)
    }

    private func item(_ transport: FakeTransport, _ row: JSONValue) {
        transport.emit("chatlist", "Item", ["acc": .string(account), "jid": row["jid"], "item": row])
    }

    private func rows(_ model: ChatsListViewModel) -> [ChatEntry] {
        (model.chats.values.first ?? []).map(\.entry)
    }

    private func entry(_ model: ChatsListViewModel, _ jid: String) -> ChatEntry? {
        rows(model).first { $0.jid == jid }
    }

    /// The `chatlist get` sent after `count` earlier ones, once it is out.
    private func heldRequest(_ transport: FakeTransport, after count: Int) async -> JSONValue? {
        await waitUntil { transport.calls("chatlist", "get").count > count }
        return transport.calls("chatlist", "get").last?.token
    }

    // MARK: - Ordering

    func testARowThatLandsWhileTheListIsAskedForWinsOverTheAnswer() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "old")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(entry(model, "ann@example.org")?.lastActivity, 100)

        server.hold = true
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let tokenRequest = await heldRequest(transport, after: 1)
        let token = try XCTUnwrap(tokenRequest)

        // A new message lands while the list is out...
        item(transport, row("ann@example.org", activity: 200, unread: 3, text: "new"))
        await eventually { entry(model, "ann@example.org")?.unread == 3 }

        // ...and the answer the backend made before it comes after it.
        transport.answer(token, [row("ann@example.org", activity: 100, text: "old"), row("bob@example.org", activity: 50, text: "hi")])
        await eventually { entry(model, "bob@example.org") != nil }
        let ann = try XCTUnwrap(entry(model, "ann@example.org"))
        XCTAssertEqual(ann.lastActivity, 200)
        XCTAssertEqual(ann.unread, 3)
        XCTAssertEqual(ann.lastMessage?.content?.body, "new")
        XCTAssertEqual(model.totalUnreadCount, 3)
    }

    func testAnOlderAnswerDoesNotReplaceANewerOne() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (model, transport) = try await model(server)

        server.hold = true
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let firstRequest = await heldRequest(transport, after: 1)
        let first = try XCTUnwrap(firstRequest)
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        let secondRequest = await heldRequest(transport, after: 2)
        let second = try XCTUnwrap(secondRequest)

        transport.answer(second, [row("ann@example.org", activity: 300, text: "c")])
        await eventually { entry(model, "ann@example.org")?.lastActivity == 300 }
        transport.answer(first, [row("ann@example.org", activity: 200, text: "b")])
        await settle()
        XCTAssertEqual(entry(model, "ann@example.org")?.lastActivity, 300)
    }

    // MARK: - Rows are kept

    func testARowWithoutItsLastMessageStaysListed() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "hello"), row("bob@example.org", activity: 90, text: "yo")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(rows(model).count, 2)

        // Re-emitted while the tail could not be read: no last_message, no date.
        item(transport, row("ann@example.org", unread: 1))
        await eventually { entry(model, "ann@example.org")?.unread == 1 }
        let ann = try XCTUnwrap(entry(model, "ann@example.org"))
        XCTAssertEqual(ann.lastActivity, 100, "the row keeps its date")
        XCTAssertEqual(ann.lastMessage?.content?.body, "hello", "and its preview")
        XCTAssertEqual(rows(model).count, 2)

        // A row that is not listed is kept, and drawn again once it is.
        item(transport, row("carol@example.org"))
        await settle()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(entry(model, "carol@example.org"))
        XCTAssertNotNil(model.entry(owner: try BareJID(account), jid: "carol@example.org"))
        item(transport, row("carol@example.org", activity: 300, text: "hi"))
        await eventually { entry(model, "carol@example.org") != nil }

        // Only a Remove drops a row.
        transport.emit("chatlist", "Remove", ["acc": .string(account), "jid": "bob@example.org"])
        await eventually { entry(model, "bob@example.org") == nil }
    }

    func testAClearedChatTakesItsEmptyRow() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "hello")]
        let (model, transport) = try await model(server)

        server.rows = [row("ann@example.org")]
        transport.emit("message", "Cleared", ["acc": .string(account), "jid": "ann@example.org"])
        item(transport, row("ann@example.org"))
        await eventually { entry(model, "ann@example.org") == nil }
        XCTAssertNil(model.entry(owner: try BareJID(account), jid: "ann@example.org")?.lastMessage)
    }

    func testAFailedOrEmptyReloadKeepsTheRows() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a"), row("bob@example.org", activity: 90, text: "b")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(rows(model).count, 2)

        server.hold = true
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let failedRequest = await heldRequest(transport, after: 1)
        let failed = try XCTUnwrap(failedRequest)
        transport.fail(failed, "store locked")
        await eventually { model.loadError != nil }
        XCTAssertEqual(rows(model).count, 2)

        // A store not open yet answers an empty list.
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let emptyRequest = await heldRequest(transport, after: 2)
        let empty = try XCTUnwrap(emptyRequest)
        transport.answer(empty, [])
        await settle()
        XCTAssertEqual(rows(model).count, 2)

        // The session coming up reseeds the account.
        server.hold = false
        server.rows = [row("ann@example.org", activity: 100, text: "a"), row("bob@example.org", activity: 90, text: "b"), row("carol@example.org", activity: 80, text: "c")]
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await eventually { rows(model).count == 3 }

        // A `connected` for a session that never went down asks nothing.
        let asked = transport.calls("chatlist", "get").count
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await settle()
        XCTAssertEqual(transport.calls("chatlist", "get").count, asked)
    }

    // MARK: - Bursts

    func testABurstOfRowsIsOnePublish() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (model, transport) = try await model(server)

        var publishes = 0
        let subscription = model.$chats.dropFirst().sink { _ in publishes += 1 }
        defer { subscription.cancel() }
        for index in 0 ..< 30 {
            item(transport, row("user\(index)@example.org", activity: Int64(200 + index), unread: 1, text: "m\(index)"))
        }
        await eventually { rows(model).count == 31 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(publishes, 1)
        XCTAssertEqual(model.totalUnreadCount, 30)
        XCTAssertEqual(rows(model).first?.jid, "user29@example.org", "newest first")
        XCTAssertTrue(transport.calls("chatlist", "get").count == 1, "a row is no reason to read the list again")
    }

    func testARoomIsAskedItsNameOncePerSession() async throws {
        let server = ChatListServer()
        let (model, transport) = try await model(server)
        let room = "team@conference.example.org?join"
        func roomRow(_ activity: Int64) -> JSONValue {
            var fields = row(room, activity: activity, text: "m").objectValue
            fields["groupchat"] = true
            return .object(fields)
        }

        item(transport, roomRow(100))
        await eventually { entry(model, room) != nil }
        await waitUntil { transport.calls("muc", "room_info").count == 1 }
        for index in 0 ..< 5 {
            item(transport, roomRow(Int64(101 + index)))
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(transport.calls("muc", "room_info").count, 1)
    }

    // MARK: - Decoding

    func testClosedIsTrueOrOne() {
        XCTAssertTrue(ChatEntry(["jid": "a@example.org", "closed": true]).closed)
        XCTAssertTrue(ChatEntry(["jid": "a@example.org", "closed": 1]).closed)
        XCTAssertFalse(ChatEntry(["jid": "a@example.org", "closed": 0]).closed)
        XCTAssertFalse(ChatEntry(["jid": "a@example.org", "closed": false]).closed)
        XCTAssertFalse(ChatEntry(["jid": "a@example.org"]).closed)
        XCTAssertFalse(ChatsListViewModel.isListed(ChatEntry(["jid": "a@example.org", "last_activity": 5, "closed": 1])))
    }
}
