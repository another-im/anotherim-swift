@testable import AnotherIM
import XCTest

/// The account's pinned messages (chatsync.tcl urn:tacky:pins:0), as
/// anotherim-js's state/pins.ts and pinned-bar.ts have them.
final class PinnedMessagesTests: XCTestCase {
    func testPinnedMessagesEventIsReadWithItsPins() {
        let event = TackyEvent(module: "chats", name: "<PinnedMessages>", args: [
            "acc": "me@x",
            "jid": "bob@x",
            "pins": [
                ["id": "s1", "at": 1_700_000_000, "timestamp": 1_000_001],
                ["id": "s2", "at": 1_700_000_100, "timestamp": 0]
            ]
        ])
        guard case .pinnedMessages(let jid, let pins) = XMPPEvent(event).kind else {
            return XCTFail("not read as pinned messages")
        }
        XCTAssertEqual(jid, "bob@x")
        XCTAssertEqual(pins.map(\.id), ["s1", "s2"])
        XCTAssertEqual(pins.map(\.timestamp), [1_000_001, 0])
    }

    func testAnEmptyListIsReadAsNoPins() {
        let event = TackyEvent(module: "chats", name: "<PinnedMessages>", args: ["acc": "me@x", "jid": "bob@x", "pins": []])
        guard case .pinnedMessages(_, let pins) = XMPPEvent(event).kind else {
            return XCTFail("not read as pinned messages")
        }
        XCTAssertTrue(pins.isEmpty)
    }

    func testOnlyThePinnedRowsAreMarked() {
        let rows = [1, 2, 3].map { TackyMessage(["timestamp": .number(Double($0)), "body": .string("m\($0)")]) }
        let items = ChatScreenLayout.buildItems(rows, pinnedTimestamps: [2])
        let marked = items.compactMap { item -> Int64? in
            guard case .message(let container) = item, container.config.isPinned else { return nil }
            return container.message.timestamp
        }
        XCTAssertEqual(marked, [2])
    }

    func testTheBarShowsOnlyPinsStoredHere() {
        let stored = TackyTypes.PinnedMessage(at: 1, id: "a", timestamp: 5)
        let elsewhere = TackyTypes.PinnedMessage(at: 2, id: "b", timestamp: 0)
        XCTAssertTrue(ChatPinnedBar.shows([elsewhere, stored]))
        XCTAssertFalse(ChatPinnedBar.shows([elsewhere]))
        XCTAssertFalse(ChatPinnedBar.shows([]))
    }
}
