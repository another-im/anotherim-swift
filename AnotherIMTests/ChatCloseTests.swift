import Foundation
import XCTest
@testable import AnotherIM

/// What `chatlist get` answers, changed by the test; `hold` leaves the
/// request out for the test to answer.
private final class CloseServer: @unchecked Sendable {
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

// Closing a chat (web's `chatActions.close` and `Store.openChat`): the user
// closes it -- the server never does -- and it leaves the list at once
// (`chatlist close`), comes back with its next message, and opening it again
// sends `chatlist reopen`.
@MainActor
final class ChatCloseTests: XCTestCase {
    private let account = "me@example.org"

    private func row(_ jid: String, activity: Int64, text: String = "m", closed: Bool = false) -> JSONValue {
        [
            "jid": .string(jid),
            "name": "",
            "last_activity": .number(Double(activity)),
            "closed": .bool(closed),
            "last_message": ["timestamp": .number(Double(activity)), "jid": .string(jid), "content": ["body": .string(text)]]
        ]
    }

    private func environment(_ server: CloseServer) async throws -> (AppEnvironment, FakeTransport) {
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
        return (env, transport)
    }

    private func model(_ server: CloseServer) async throws -> (ChatsListViewModel, FakeTransport) {
        let (env, transport) = try await environment(server)
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return (model, transport)
    }

    private func jids(_ model: ChatsListViewModel) -> [String] {
        (model.chats.values.first ?? []).map(\.entry.jid)
    }

    private func item(_ model: ChatsListViewModel, _ jid: String) throws -> ChatListItem {
        try XCTUnwrap(model.chats.values.first?.first { $0.entry.jid == jid })
    }

    private func emitItem(_ transport: FakeTransport, _ row: JSONValue) {
        transport.emit("chatlist", "Item", ["acc": .string(account), "jid": row["jid"], "item": row])
    }

    private func eventually(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while clock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("the condition did not hold", file: file, line: line)
    }

    // MARK: - Close

    func testCloseSendsChatlistCloseHidesTheRowAndANewMessageBringsItBack() async throws {
        let server = CloseServer()
        server.rows = [row("ann@example.org", activity: 200), row("bob@example.org", activity: 100)]
        let (model, transport) = try await model(server)
        XCTAssertEqual(jids(model), ["ann@example.org", "bob@example.org"])

        await model.close(try item(model, "ann@example.org"))
        // Gone at once, before the backend says so.
        XCTAssertEqual(jids(model), ["bob@example.org"])
        let sent = try XCTUnwrap(transport.last("chatlist", "close"))
        XCTAssertEqual(sent.args["acc"].stringValue, account)
        XCTAssertEqual(sent.args["jid"].stringValue, "ann@example.org")

        // The backend's row confirms it; the chat is kept, only not drawn.
        emitItem(transport, row("ann@example.org", activity: 200, closed: true))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(jids(model), ["bob@example.org"])
        XCTAssertEqual(model.entry(owner: try BareJID(account), jid: "ann@example.org")?.closed, true)

        // Its next message brings it back.
        emitItem(transport, row("ann@example.org", activity: 300, text: "again", closed: false))
        await eventually { jids(model) == ["ann@example.org", "bob@example.org"] }
    }

    func testAClosedRowStaysHiddenOverAnAnswerThatWasOut() async throws {
        let server = CloseServer()
        server.rows = [row("ann@example.org", activity: 200), row("bob@example.org", activity: 100)]
        let (model, transport) = try await model(server)

        server.hold = true
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        await waitUntil { transport.calls("chatlist", "get").count > 1 }
        let token = try XCTUnwrap(transport.calls("chatlist", "get").last?.token)

        await model.close(try item(model, "ann@example.org"))
        // The answer was made before the close.
        transport.answer(token, .array([row("ann@example.org", activity: 200), row("bob@example.org", activity: 100)]))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(jids(model), ["bob@example.org"])
    }

    func testTheSelfChatHasNoClose() async throws {
        let server = CloseServer()
        var me = row(account, activity: 300).objectValue
        me["self_chat"] = true
        server.rows = [.object(me), row("bob@example.org", activity: 100)]
        let (model, transport) = try await model(server)

        let selfChat = try item(model, account)
        XCTAssertFalse(selfChat.isClosable)
        XCTAssertTrue(try item(model, "bob@example.org").isClosable)
        await model.close(selfChat)
        await settle()
        XCTAssertTrue(transport.calls("chatlist", "close").isEmpty)
        XCTAssertEqual(jids(model).count, 2)
    }

    func testARoomWeAreInLeavesWhenClosed() throws {
        let owner = try BareJID(account)
        func room(_ fields: TackyArgs) -> ChatListItem {
            var all: TackyArgs = ["jid": "team@conference.example.org?join", "groupchat": true]
            all.merge(fields) { $1 }
            return ChatListItem(owner: owner, entry: ChatEntry(.object(all)))
        }
        XCTAssertTrue(room(["room_state": "joined"]).closeLeavesRoom)
        XCTAssertTrue(room(["autojoin": true, "room_state": "idle"]).closeLeavesRoom)
        XCTAssertFalse(room(["room_state": "idle"]).closeLeavesRoom)
        XCTAssertFalse(ChatListItem(owner: owner, entry: ChatEntry(["jid": "a@example.org"])).closeLeavesRoom)
    }

    func testASearchFindsAClosedChat() async throws {
        let server = CloseServer()
        server.rows = [row("ann@example.org", activity: 200, closed: true), row("bob@example.org", activity: 100)]
        let (model, _) = try await model(server)
        XCTAssertEqual(jids(model), ["bob@example.org"])

        model.searchString = "ann"
        XCTAssertEqual(jids(model), ["ann@example.org"])
        XCTAssertFalse(try item(model, "ann@example.org").isClosable, "a closed chat has nothing to close")
    }

    // MARK: - Reopen

    func testOpeningAClosedChatReopensIt() async throws {
        let server = CloseServer()
        server.rows = [row("ann@example.org", activity: 200, closed: true)]
        let (env, transport) = try await environment(server)

        let chat = ChatViewModel(appEnv: env, owner: try BareJID(account), peer: try BareJID("ann@example.org"))
        await chat.start()
        defer { chat.stop() }
        await waitUntil { !transport.calls("chatlist", "reopen").isEmpty }
        let sent = try XCTUnwrap(transport.last("chatlist", "reopen"))
        XCTAssertEqual(sent.args["acc"].stringValue, account)
        XCTAssertEqual(sent.args["jid"].stringValue, "ann@example.org")
    }

    func testOpeningAnOpenChatSendsNoReopen() async throws {
        let server = CloseServer()
        server.rows = [row("ann@example.org", activity: 200)]
        let (env, transport) = try await environment(server)

        let chat = ChatViewModel(appEnv: env, owner: try BareJID(account), peer: try BareJID("ann@example.org"))
        await chat.start()
        defer { chat.stop() }
        await settle()
        XCTAssertTrue(transport.calls("chatlist", "reopen").isEmpty)
    }
}
