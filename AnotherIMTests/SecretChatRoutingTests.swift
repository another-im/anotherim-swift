@testable import AnotherIM
import XCTest

/// a secret chat beside its contact's ordinary one: whom it is with, and what a tap opens
@MainActor
final class SecretChatRoutingTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let entry = ChatEntry([
        "jid": "ann@example.org/Phone", "kind": "secret", "peer": "ann@example.org", "resource": "Phone", "name": "Ann", "otr_state": "encrypted"
    ])

    func testTheRowIsItsContacts() {
        let item = ChatListItem(owner: owner, entry: entry)
        XCTAssertEqual(item.peer, ann, "their picture")
        XCTAssertEqual(item.blockKey, "ann@example.org")
        XCTAssertEqual(item.displayName, "Ann")
        XCTAssertNil(ChatListItem(owner: owner, entry: ChatEntry(["jid": "room@muc.example.org/Ann", "pm": true])).peer)
    }

    func testItsChatIsTheDeviceNotTheContact() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let chat = try XCTUnwrap(ChatViewModel(appEnv: env, owner: owner, privateChat: entry))
        XCTAssertEqual(chat.chatJID, "ann@example.org/Phone")
        XCTAssertEqual(chat.peer, ann)
        XCTAssertEqual(chat.title, "Ann")
        XCTAssertNotNil(chat.secret)
        XCTAssertFalse(chat.isPrivateInRoom)
        XCTAssertNil(chat.privateRoom)
        XCTAssertFalse(chat.supportsOMEMO)
        XCTAssertFalse(chat.canClearHistory)
        XCTAssertNil(ChatViewModel(appEnv: env, owner: owner, peer: ann).secret)
    }

    func testDeletedItIsNotReadAgain() async throws {
        let transport = FakeTransport()
        transport.answerRequests { "\($0.module) \($0.method)" == "account list" ? [.string("me@example.org")] : .null }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let chat = try XCTUnwrap(ChatViewModel(appEnv: env, owner: owner, privateChat: entry))
        await chat.start()
        await waitUntil { transport.calls("message", "history").count == 1 }
        await settle()
        transport.emit("message", "Cleared", ["acc": "me@example.org", "jid": "ann@example.org/Phone"])
        await settle()
        XCTAssertEqual(transport.calls("message", "history").count, 1, "the server's archive would fill it again")
        transport.emit("message", "Cleared", ["acc": "me@example.org", "jid": ""])
        await waitUntil { transport.calls("message", "history").count == 2 }
        chat.stop()
    }

    func testThePaneTellsItFromItsContacts() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let pane = ChatPane()
        let ordinary = ChatEntry(["jid": "ann@example.org", "name": "Ann"])
        pane.show(ChatViewModel(appEnv: env, owner: owner, peer: ann, entry: ordinary))
        XCTAssertFalse(pane.isShowing(ChatListItem(owner: owner, entry: entry)))
        pane.show(try XCTUnwrap(ChatViewModel(appEnv: env, owner: owner, privateChat: entry)))
        XCTAssertEqual(pane.chat?.chatJID, "ann@example.org/Phone")
        XCTAssertTrue(pane.isShowing(ChatListItem(owner: owner, entry: entry)))
        XCTAssertFalse(pane.isShowing(ChatListItem(owner: owner, entry: ordinary)))
        XCTAssertFalse(pane.isShowing(owner: owner, peer: ann), "the contact's row opens the ordinary chat")
        pane.close()
    }

    func testTheKeysStepThroughIt() throws {
        let rows = [ChatEntry(["jid": "ann@example.org"]), entry, ChatEntry(["jid": "bob@example.org"])].map { ChatListItem(owner: owner, entry: $0) }
        XCTAssertEqual(ChatsListViewModel.step(rows, from: (owner, "ann@example.org"), by: 1)?.entry.jid, "ann@example.org/Phone")
        XCTAssertEqual(ChatsListViewModel.step(rows, from: (owner, "ann@example.org/Phone"), by: 1)?.entry.jid, "bob@example.org")
    }
}
