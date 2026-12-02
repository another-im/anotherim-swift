@testable import AnotherIM
import XCTest

final class ChatMuteTests: XCTestCase {
    private func room(muted: Bool, notify: String, until: String = "") -> ChatEntry {
        ChatEntry(["jid": "club@muc.example.org?join", "groupchat": true, "muted": .bool(muted), "notify": .string(notify), "muted_until": .string(until)])
    }

    func testARoomOnItsDefaultIsMentionsOnlyAndNoChoiceToUnmute() {
        let fresh = room(muted: false, notify: "mentions")
        XCTAssertEqual(fresh.roomNotifyMode(), .mentions)
        XCTAssertEqual(ChatNotifyLevel(entry: fresh), .mentions)
        XCTAssertFalse(fresh.isMutedByUser())
        let flagged = room(muted: true, notify: "mentions", until: "never")
        XCTAssertTrue(flagged.isMuted(), "the counts read it as muted")
        XCTAssertFalse(flagged.isMutedByUser(), "but the bell does not")
        XCTAssertEqual(RoomPresentation.NotificationMode(entry: flagged), .mentions)
    }

    func testASilencedRoomAndAMutedChatAreOff() {
        let silenced = room(muted: true, notify: "none", until: "never")
        XCTAssertEqual(silenced.roomNotifyMode(), .muted)
        XCTAssertEqual(ChatNotifyLevel(entry: silenced), .off)
        XCTAssertEqual(RoomPresentation.NotificationMode(entry: silenced), RoomPresentation.NotificationMode.none)
        let chat = ChatEntry(["jid": "ann@example.org", "muted": true, "muted_until": "never"])
        XCTAssertTrue(chat.isMutedByUser())
        XCTAssertEqual(ChatNotifyLevel(entry: chat), .off)
    }

    func testARoomMutedWithNothingSaidIsNotTheUsersMute() {
        let unsaid = room(muted: true, notify: "", until: "never")
        XCTAssertNil(unsaid.roomNotifyMode())
        XCTAssertFalse(unsaid.isMutedByUser())
        XCTAssertEqual(ChatNotifyLevel(entry: unsaid), .all)
    }
}
