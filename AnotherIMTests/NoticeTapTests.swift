import XCTest
@testable import AnotherIM

/// a tapped notice opens the chat its thread names (`NoticeTapRoute`, `NoticeTapInbox`)
@MainActor
final class NoticeTapTests: XCTestCase {
    private let ann = try! BareJID("Ann@example.org") // swiftlint:disable:this force_try
    private let annex = try! BareJID("ann@example.org.uk") // swiftlint:disable:this force_try

    private func row(_ jid: String, _ extra: [String: JSONValue] = [:]) -> ChatEntry {
        var object: [String: JSONValue] = ["jid": .string(jid), "kind": "chat", "source": "free"]
        object.merge(extra) { $1 }
        return ChatEntry(.object(object))
    }

    func testTheThreadNamesItsAccountAndChat() throws {
        let thread = AppPushThread.identifier(account: ann.rawValue, chat: "Bob@example.org")
        let found = try XCTUnwrap(NoticeTapRoute.chat(thread: thread, accounts: [annex, ann]))
        XCTAssertEqual(found.account, ann)
        XCTAssertEqual(found.chat, "bob@example.org")
        let other = try XCTUnwrap(NoticeTapRoute.chat(thread: "ann@example.org.uk|bob@example.org", accounts: [ann, annex]))
        XCTAssertEqual(other.account, annex, "the account whose whole address leads")
        XCTAssertNil(NoticeTapRoute.chat(thread: thread, accounts: [annex]), "an account not enabled here")
        XCTAssertNil(NoticeTapRoute.chat(thread: "ann@example.org|", accounts: [ann]))
        XCTAssertNil(NoticeTapRoute.chat(thread: "", accounts: [ann]))
    }

    func testTheRowIsTheOneWithTheSameThread() throws {
        let bob = row("bob@example.org")
        let room = row("patrol@muc.example.org?join", ["kind": "muc", "groupchat": true])
        let kettle = row("patrol@muc.example.org/Kettle", ["pm": true, "room": "patrol@muc.example.org?join", "nick": "Kettle"])
        let other = row("patrol@muc.example.org/kettle", ["pm": true, "room": "patrol@muc.example.org?join", "nick": "kettle"])
        let rows = [bob, room, other, kettle]
        func found(_ chat: String, isPrivate: Bool = false) -> String? {
            let thread = AppPushThread.identifier(account: ann.rawValue, chat: chat, isPrivate: isPrivate)
            return NoticeTapRoute.row(thread: thread, account: ann, rows: rows)?.jid
        }
        XCTAssertEqual(found("Bob@example.org/phone"), "bob@example.org")
        XCTAssertEqual(found("patrol@muc.example.org"), "patrol@muc.example.org?join", "a room's row, not its private message's")
        XCTAssertEqual(found("patrol@muc.example.org/Kettle", isPrivate: true), "patrol@muc.example.org/Kettle", "not kettle's")
        XCTAssertNil(found("carol@example.org"))
        XCTAssertNil(NoticeTapRoute.row(thread: "ann@example.org.uk|bob@example.org", account: ann, rows: rows), "another account's thread")
    }

    func testASecretChatsThreadIsNotItsContacts() {
        let rows = [row("bob@example.org"), row("bob@example.org/Phone", ["kind": "secret", "peer": "bob@example.org"])]
        func found(_ thread: String) -> String? {
            NoticeTapRoute.row(thread: thread, account: ann, rows: rows)?.jid
        }
        XCTAssertEqual(found("ann@example.org|bob@example.org/Phone"), "bob@example.org/Phone")
        XCTAssertEqual(found("ann@example.org|bob@example.org"), "bob@example.org")
        XCTAssertNil(found("ann@example.org|bob@example.org/tablet"), "a chat that is no more opens no other")
    }

    func testTheInboxHoldsTheLastTapUntilTaken() {
        let inbox = NoticeTapInbox()
        inbox.receive(thread: "")
        XCTAssertNil(inbox.thread, "a notice with no thread opens the app only")
        inbox.receive(thread: "ann@example.org|bob@example.org")
        inbox.receive(thread: "ann@example.org|carol@example.org")
        XCTAssertEqual(inbox.take(), "ann@example.org|carol@example.org")
        XCTAssertNil(inbox.take())
    }

    func testAPrivateChatWithNoRowKeepsTheNicksCase() throws {
        let thread = AppPushThread.identifier(account: ann.rawValue, chat: "patrol@muc.example.org/Kettle", isPrivate: true)
        let named = try XCTUnwrap(NoticeTapRoute.chat(thread: thread, accounts: [ann]))
        XCTAssertEqual(ChatEntry.privateMessage(jid: named.chat)?.privateNick, "Kettle")
    }

    func testAChatOnTopIsOnScreenInTheBackgroundToo() {
        let looking = ChatLooking()
        let thread = AppPushThread.identifier(account: ann.rawValue, chat: "patrol@muc.example.org/Kettle", isPrivate: true)
        looking.opened(account: ann, chat: "patrol@muc.example.org/Kettle")
        XCTAssertTrue(looking.isOnScreen(thread: thread))
        XCTAssertFalse(looking.isLooking(thread: thread), "not looked at with the app away")
        looking.setInFront(true)
        XCTAssertTrue(looking.isLooking(thread: thread))
        XCTAssertFalse(looking.isOnScreen(thread: AppPushThread.identifier(account: ann.rawValue, chat: "patrol@muc.example.org")), "its room is another chat")
        looking.closed(account: ann, chat: "patrol@muc.example.org/Kettle")
        XCTAssertFalse(looking.isOnScreen(thread: thread))
    }
}
