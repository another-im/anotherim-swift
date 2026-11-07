import Foundation
import XCTest
@testable import AnotherIM

/// The chat list's rule for rows (GROUPCHATS-SPEC.md §5.1).
final class ChatListRuleTests: XCTestCase {
    func testAContactIsListedOnlyAsAConversation() {
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b"])), "a roster contact never written to")
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "last_activity": 5])))
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "draft": "hi"])))
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "draft": "  "])))
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(["jid": "me@b", "self": true])), "Saved messages")
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "autojoin": true])), "autojoin is a room's")
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "last_activity": 5, "closed": true])))
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": ""])))
    }

    func testARoomNeedsSomethingToIt() {
        let bare: [String: JSONValue] = ["jid": "r@c?join", "kind": "muc"]
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(.object(bare))), "a bookmark alone")
        for (key, value) in [("last_activity", JSONValue.number(5)), ("autojoin", .bool(true)), ("invited", .bool(true)),
                             ("room_state", .string("joining")), ("room_state", .string("joined")), ("draft", .string("hi"))] {
            var args = bare
            args[key] = value
            XCTAssertTrue(RoomPresentation.isListed(ChatEntry(.object(args))), key)
        }
        var idle = bare
        idle["room_state"] = "idle"
        idle["draft"] = "   "
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(.object(idle))))
        var closed = bare
        closed["autojoin"] = true
        closed["closed"] = true
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(.object(closed))), "closed wins")
        var withHistory = bare
        withHistory["last_message"] = ["timestamp": 1, "content": ["type": "text", "body": "x"]]
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(.object(withHistory))))
    }
}
