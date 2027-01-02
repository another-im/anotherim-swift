import Foundation
import XCTest
@testable import AnotherIM

/// The forward window (ChatForwardPicker.swift, after anotherim-js
/// chat-picker.ts's forward mode and state/forward.ts): which chats it
/// lists and in what order, what its button says, the forward that waits
/// over one chat's composer, and the frames a comment and the forwards go
/// out as.
@MainActor
final class ChatForwardTests: XCTestCase {
    private let account = "me@example.org"
    private let source = "ann@example.org"

    private func entry(_ jid: String, _ fields: [String: JSONValue] = [:]) -> ChatEntry {
        var object: [String: JSONValue] = ["jid": .string(jid), "kind": "chat", "source": "roster", "subscription": "both"]
        object.merge(fields) { $1 }
        return ChatEntry(.object(object))
    }

    private func message(_ timestamp: Int64, body: String = "words", fields: [String: JSONValue] = [:]) -> TackyMessage {
        var all: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "id": .string("r\(timestamp)"), "content": ["type": "text", "body": .string(body)]]
        all.merge(fields) { $1 }
        return TackyMessage(.object(all))
    }

    private func rows(_ entries: [ChatEntry], source: String? = nil) throws -> [ForwardTarget] {
        ForwardTargets.rows(entries, owner: try BareJID(account), source: source ?? self.source)
    }

    // MARK: - The list

    func testSavedMessagesFirstThenTheChatsInTheListsOrderThenTheContactsByName() throws {
        let list = try rows([
            entry("old@example.org", ["last_activity": 100, "name": "Old"]),
            entry("zed@example.org", ["name": "Zed"]),
            entry("new@example.org", ["last_activity": 300, "name": "New"]),
            entry("pinned@example.org", ["last_activity": 50, "pinned": 1, "name": "Pinned"]),
            entry("amy@example.org", ["name": "Amy"]),
            entry(account, ["self": true, "last_activity": 10])
        ])
        XCTAssertEqual(list.map(\.jid), [
            account, "pinned@example.org", "new@example.org", "old@example.org", "amy@example.org", "zed@example.org"
        ])
        XCTAssertEqual(list.map(\.section), [.chats, .chats, .chats, .chats, .contacts, .contacts])
        XCTAssertTrue(list[0].isSelf)
        XCTAssertEqual(list[0].name, String(localized: .chatsListSelfNotes))
    }

    func testTheSourceChatASecretChatABlockedOneAndAClosedRoomAreLeftOut() throws {
        let list = try rows([
            entry(source, ["last_activity": 5]),
            entry("ann@example.org/otr", ["kind": "secret", "last_activity": 4]),
            entry("bad@example.org", ["blocked": true, "last_activity": 3]),
            entry("gone@muc.example.org?join", ["kind": "muc", "groupchat": true, "closed": true]),
            entry("left@muc.example.org?join", ["kind": "muc", "groupchat": true, "name": "Left"])
        ])
        XCTAssertEqual(list.map(\.jid), [account, "left@muc.example.org?join"])
        XCTAssertTrue(list[1].isRoom)
        XCTAssertEqual(list[1].section, .chats)
    }

    func testSavedMessagesIsListedWithNoRowAndLeftOutWhenTheMessagesAreThere() throws {
        XCTAssertEqual(try rows([]).map(\.jid), [account])
        XCTAssertEqual(try rows([entry("bob@example.org")], source: account).map(\.jid), ["bob@example.org"])
    }

    func testAContactWithNoNameIsNamedByTheAddress() throws {
        let list = try rows([entry("carol@example.org")])
        XCTAssertEqual(list.last?.name, "carol")
    }

    func testTheSearchMatchesTheNameOrTheAddressAndKeepsTheOrder() throws {
        let list = try rows([
            entry("bob@example.org", ["name": "Robert", "last_activity": 2]),
            entry("rob@example.net", ["name": "Other", "last_activity": 1])
        ])
        XCTAssertEqual(ForwardTargets.filter(list, query: " rob ").map(\.jid), ["bob@example.org", "rob@example.net"])
        XCTAssertEqual(ForwardTargets.filter(list, query: "EXAMPLE.NET").map(\.jid), ["rob@example.net"])
        XCTAssertEqual(ForwardTargets.filter(list, query: "").count, list.count)
    }

    func testThePickedGoInTheListsOrderNotTheTicks() throws {
        let list = try rows([
            entry("b@example.org", ["last_activity": 2]),
            entry("c@example.org", ["last_activity": 1])
        ])
        XCTAssertEqual(ForwardTargets.picked(["c@example.org", account], in: list).map(\.jid), [account, "c@example.org"])
    }

    func testTheButtonSaysWhatAPressWouldDo() {
        let one = ForwardTarget(jid: "b@example.org", name: "Bob", isRoom: false, isSelf: false, section: .chats)
        let two = ForwardTarget(jid: "c@example.org", name: "Cy", isRoom: false, isSelf: false, section: .chats)
        XCTAssertEqual(ChatForwardPicker.actionTitle([]), "Select chats")
        XCTAssertEqual(ChatForwardPicker.actionTitle([one]), "Forward to Bob")
        XCTAssertEqual(ChatForwardPicker.actionTitle([one, two]), "Send to 2 chats")
    }

    // MARK: - The forward over a composer

    func testOneMessageIsShownByItsWordsAndItsAuthor() throws {
        let pending = try XCTUnwrap(ChatPendingForward([message(1, body: "hello")], sourceChat: source) { _ in "Ann" })
        XCTAssertEqual(pending.author, "Ann")
        XCTAssertEqual(pending.body, "hello")
        XCTAssertEqual(pending.timestamps, [1])
    }

    func testSeveralGoOldestFirstUnderTheirAuthorsOnceEachAndARetractedOneIsDropped() throws {
        let messages = [
            message(3, fields: ["is_outgoing": true]),
            message(1),
            message(2, fields: ["retracted": true]),
            message(4)
        ]
        let pending = try XCTUnwrap(ChatPendingForward(messages, sourceChat: source) { $0.isOutgoing ? "You" : "Ann" })
        XCTAssertEqual(pending.timestamps, [1, 3, 4])
        XCTAssertEqual(pending.author, "Ann, You")
        XCTAssertEqual(pending.body, "3 messages")
        XCTAssertNil(ChatPendingForward([message(2, fields: ["retracted": true])], sourceChat: source) { _ in "" })
    }

    // MARK: - Frames

    private func viewModel(peer: String) async throws -> (ChatViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "blocking list": return []
            case "message send": return 1
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return (ChatViewModel(appEnv: env, owner: try BareJID(account), peer: try BareJID(peer)), transport)
    }

    func testACommentGoesToEachChatAheadOfItsForwards() async throws {
        let (model, transport) = try await viewModel(peer: source)
        model.forward([message(2), message(1)], to: ["x@example.org", "y@example.org"], comment: " look ")
        await waitUntil { transport.calls("message", "forward").count == 4 }
        let sends = transport.calls("message", "send")
        XCTAssertEqual(sends.map(\.args["chat"].stringValue), ["x@example.org", "y@example.org"])
        XCTAssertEqual(sends.map(\.args["body"].stringValue), ["look", "look"])
        let forwards = transport.calls("message", "forward").map { "\($0.args["to"].stringValue) \($0.args["id"].stringValue)" }
        XCTAssertEqual(forwards, ["x@example.org r1", "x@example.org r2", "y@example.org r1", "y@example.org r2"])
    }

    func testThePendingForwardIsSentFromItsChatToThisOneAndDropped() async throws {
        let (model, transport) = try await viewModel(peer: "bob@example.org")
        model.pendingForward = ChatPendingForward([message(7), message(5)], sourceChat: source) { _ in "Ann" }
        let sent = await model.sendPendingForward(comment: "", options: ChatSendOptions())
        XCTAssertTrue(sent)
        XCTAssertNil(model.pendingForward)
        await waitUntil { transport.calls("message", "forward").count == 2 }
        let forwards = transport.calls("message", "forward")
        XCTAssertEqual(forwards.map(\.args["chat"].stringValue), [source, source])
        XCTAssertEqual(forwards.map(\.args["to"].stringValue), ["bob@example.org", "bob@example.org"])
        XCTAssertEqual(forwards.map(\.args["id"].stringValue), ["r5", "r7"])
        XCTAssertTrue(transport.calls("message", "send").isEmpty)
    }

    func testThePendingForwardsCommentGoesAheadOfAllItsForwards() async throws {
        let (model, transport) = try await viewModel(peer: "bob@example.org")
        await model.start()
        model.pendingForward = ChatPendingForward([message(7), message(5), message(6)], sourceChat: source) { _ in "Ann" }
        let sent = await model.sendPendingForward(comment: " look ", options: ChatSendOptions())
        XCTAssertTrue(sent)
        await waitUntil { transport.calls("message", "forward").count == 3 && transport.calls("message", "send").count == 1 }
        let order = transport.sent.filter { $0.module == "message" && ["send", "forward"].contains($0.method) }
            .map { $0.method == "send" ? $0.args["body"].stringValue : $0.args["id"].stringValue }
        XCTAssertEqual(order, ["look", "r5", "r6", "r7"])
        model.stop()
    }

    // MARK: - Encrypted into the clear

    func testOnlyAnEncryptedForwardMarksThePlaintextChats() {
        XCTAssertFalse(ForwardTargets.carriesEncryption([message(1), message(2)]))
        XCTAssertTrue(ForwardTargets.carriesEncryption([message(1), message(2, fields: ["encryption": "omemo"])]))
        // A retracted row is not forwarded, so it marks nothing.
        XCTAssertFalse(ForwardTargets.carriesEncryption([message(3, fields: ["encryption": "omemo", "retracted": true])]))
    }

    func testATargetsEncryptionIsAskedByItsBareJID() async throws {
        let (model, transport) = try await viewModel(peer: source)
        transport.answerRequests { frame in
            guard frame.method == "is_enabled" else { return nil }
            return .bool(frame.args["jid"].stringValue == "x@example.org")
        }
        let contact = await model.forwardTargetEncrypted("x@example.org")
        let room = await model.forwardTargetEncrypted("room@muc.example.org?join")
        XCTAssertEqual(contact, true)
        XCTAssertEqual(room, false)
        // The chat's own line may ask about the source chat; the targets are asked bare.
        let asked = transport.calls("omemo", "is_enabled").filter { $0.args["jid"].stringValue != source }
        XCTAssertEqual(asked.map(\.args["jid"].stringValue), ["x@example.org", "room@muc.example.org"])
        XCTAssertEqual(asked.map(\.args["acc"].stringValue), [account, account])
    }
}
