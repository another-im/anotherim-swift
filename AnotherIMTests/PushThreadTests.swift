import XCTest
@testable import AnotherIM

/// A chat's notification thread, which the push extension sets and the app
/// withdraws a chat's notices by (`AppPushThread`,
/// `ChatNotificationWithdrawal`).
final class PushThreadTests: XCTestCase {
    func testThreadIsAccountAndChatTheAddressesLowercasedAndANickAsItIs() {
        XCTAssertEqual(AppPushThread.identifier(account: "Ann@Example.org", chat: " Bob@Example.org "), "ann@example.org|bob@example.org")
        XCTAssertEqual(AppPushThread.identifier(account: "ann@example.org", chat: "Bob@example.org/Phone"), "ann@example.org|bob@example.org", "a device's resource dropped")
        XCTAssertEqual(
            AppPushThread.identifier(account: "ann@example.org", chat: "Room@conference.example.org/Nick", isPrivate: true), "ann@example.org|room@conference.example.org/Nick",
            "a room's private message has a thread of its own"
        )
        XCTAssertNotEqual(
            AppPushThread.identifier(account: "ann@example.org", chat: "room@conference.example.org/Nick", isPrivate: true),
            AppPushThread.identifier(account: "ann@example.org", chat: "room@conference.example.org/nick", isPrivate: true),
            "Nick and nick are two people"
        )
        let rooms: (String) -> Bool = { $0 == "room@conference.example.org" }
        XCTAssertTrue(AppPushThread.isPrivate("Room@conference.example.org/Nick", isRoom: rooms))
        XCTAssertFalse(AppPushThread.isPrivate("room@conference.example.org", isRoom: rooms))
        XCTAssertFalse(AppPushThread.isPrivate("bob@example.org/phone", isRoom: rooms))
    }

    func testWithdrawalMatchesTheChatsThreadOnly() throws {
        let account = try BareJID("ann@example.org")
        let thread = ChatNotificationWithdrawal.thread(account: account, chat: "Bob@example.org")
        XCTAssertEqual(thread, AppPushThread.identifier(account: "ann@example.org", chat: "bob@example.org"))
        let delivered: [(identifier: String, thread: String)] = [
            // iOS names a pushed notice: a random id, or the push's collapse id.
            (identifier: "9F1C2B7E-0000-4000-8000-000000000001", thread: "ann@example.org|bob@example.org"),
            (identifier: "q3Jx0Lw2c9yTgk1vR8mN5A", thread: "ann@example.org|bob@example.org"),
            (identifier: "9F1C2B7E-0000-4000-8000-000000000002", thread: "ann@example.org|bob@example.org.uk"),
            (identifier: "9F1C2B7E-0000-4000-8000-000000000003", thread: "carol@example.org|bob@example.org")
        ]
        XCTAssertEqual(
            ChatNotificationWithdrawal.identifiers(in: thread, of: delivered),
            ["9F1C2B7E-0000-4000-8000-000000000001", "q3Jx0Lw2c9yTgk1vR8mN5A"]
        )
    }
}
