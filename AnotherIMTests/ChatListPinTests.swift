@testable import AnotherIM
import XCTest

// Pinned chats as the account's other clients have them: places counted
// from the top, and a room's pin read back from its bookmark (XEP-0469).
@MainActor
final class ChatListPinTests: XCTestCase {
    private func item(_ jid: String, pinned: Int, activity: Int64 = 0) throws -> ChatListItem {
        ChatListItem(owner: try BareJID("me@example.org"), entry: ChatEntry([
            "jid": .string(jid), "pinned": .number(Double(pinned)), "last_activity": .number(Double(activity))
        ]))
    }

    private func bookmark(_ jid: String, pinned: Bool) -> TackyTypes.Bookmark {
        TackyTypes.Bookmark(fromWire: ["jid": .string(jid), "autojoin": .bool(true), "pinned": .bool(pinned)])
    }

    func testPinnedPlaceOneIsOnTop() throws {
        let rows = try [
            item("c@example.org", pinned: 0, activity: 9),
            item("second@example.org", pinned: 2),
            item("first@example.org", pinned: 1),
            item("third@example.org", pinned: 3)
        ]
        XCTAssertEqual(ChatsListViewModel.sorted(rows).map(\.entry.jid), [
            "first@example.org", "second@example.org", "third@example.org", "c@example.org"
        ])
    }

    func testFirstReadOnlyNotesThenAChangeIsAnotherClients() {
        let mirror = RoomPinMirror.shared
        let acc = "pins-\(UUID().uuidString)@example.org"
        XCTAssertEqual(mirror.scan(acc: acc, rows: [bookmark("hike@conf.example.org", pinned: false)]), [])
        XCTAssertEqual(mirror.scan(acc: acc, rows: [bookmark("hike@conf.example.org", pinned: true)]), ["hike@conf.example.org"])
        XCTAssertEqual(mirror.scan(acc: acc, rows: [bookmark("hike@conf.example.org", pinned: true)]), [])
        // A bookmark new to the session carries no choice yet.
        XCTAssertEqual(mirror.scan(acc: acc, rows: [
            bookmark("hike@conf.example.org", pinned: true), bookmark("new@conf.example.org", pinned: true)
        ]), [])
    }
}
