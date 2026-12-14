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
