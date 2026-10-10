import Foundation
import XCTest
@testable import AnotherIM

/// The chat list's order (`ChatsListViewModel.sorted`) as anotherim-js's
/// `byPin` (state/chat-actions.ts) has it: the pinned run first, place 1 on
/// top, so a pin order synced from another device (chatpinsync.tcl) reads
/// the same here; then the rest by the last activity, newest first.
final class ChatListOrderTests: XCTestCase {
    private func item(_ jid: String, pinned: Int = 0, activity: Int64 = 0) throws -> ChatListItem {
        let row: TackyArgs = ["jid": .string(jid), "name": "", "pinned": .number(Double(pinned)), "last_activity": .number(Double(activity))]
        return ChatListItem(owner: try BareJID("ann@example.org"), entry: ChatEntry(.object(row)))
    }

    func testThePinnedRunComesFirstInItsPlaces() throws {
        let rows = [
            try item("new@example.org", activity: 300),
            try item("second@example.org", pinned: 2, activity: 100),
            try item("old@example.org", activity: 50),
            try item("first@example.org", pinned: 1, activity: 10)
        ]
        XCTAssertEqual(
            ChatsListViewModel.sorted(rows).map(\.entry.jid),
            ["first@example.org", "second@example.org", "new@example.org", "old@example.org"]
        )
    }

    func testAPlaceSkippedForAChatWithNoRowKeepsTheOrder() throws {
        // Pinned elsewhere at place 2, no row here yet: 1 and 3 stay in order.
        let rows = [try item("third@example.org", pinned: 3), try item("first@example.org", pinned: 1)]
        XCTAssertEqual(ChatsListViewModel.sorted(rows).map(\.entry.jid), ["first@example.org", "third@example.org"])
    }
}
