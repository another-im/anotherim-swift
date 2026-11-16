@testable import AnotherIM
import XCTest

// Ctrl+Tab and Ctrl+Shift+Tab through the chats as listed (web's
// `state/keys.ts` stepChat): wrapping at both ends, the first or the last
// row with no chat open, every account's rows in the list's order.
@MainActor
final class ChatListStepTests: XCTestCase {
    private func item(_ jid: String, owner: String = "me@example.org") throws -> ChatListItem {
        ChatListItem(owner: try BareJID(owner), entry: ChatEntry(["jid": .string(jid)]))
    }

    private func at(_ jid: String, owner: String = "me@example.org") throws -> (owner: BareJID, peer: BareJID) {
        (owner: try BareJID(owner), peer: try BareJID(jid))
    }

    private func rows() throws -> [ChatListItem] {
        try [item("a@example.org"), item("b@example.org"), item("c@example.org")]
    }

    func testForwardTakesTheNextRow() throws {
        let next = ChatsListViewModel.step(try rows(), from: try at("a@example.org"), by: 1)
        XCTAssertEqual(next?.entry.jid, "b@example.org")
    }

    func testBackwardTakesThePreviousRow() throws {
        let previous = ChatsListViewModel.step(try rows(), from: try at("c@example.org"), by: -1)
        XCTAssertEqual(previous?.entry.jid, "b@example.org")
    }

    func testTheEndsWrap() throws {
        XCTAssertEqual(ChatsListViewModel.step(try rows(), from: try at("c@example.org"), by: 1)?.entry.jid, "a@example.org")
        XCTAssertEqual(ChatsListViewModel.step(try rows(), from: try at("a@example.org"), by: -1)?.entry.jid, "c@example.org")
    }

    func testNoChatOpenStartsAtAnEnd() throws {
        XCTAssertEqual(ChatsListViewModel.step(try rows(), from: nil, by: 1)?.entry.jid, "a@example.org")
        XCTAssertEqual(ChatsListViewModel.step(try rows(), from: nil, by: -1)?.entry.jid, "c@example.org")
    }

    /// A chat the folder or the search hides counts as none open.
    func testAnOpenChatNotListedStartsAtAnEnd() throws {
        XCTAssertEqual(ChatsListViewModel.step(try rows(), from: try at("z@example.org"), by: 1)?.entry.jid, "a@example.org")
        XCTAssertEqual(ChatsListViewModel.step(try rows(), from: try at("z@example.org"), by: -1)?.entry.jid, "c@example.org")
    }

    func testAnEmptyListOpensNothing() {
        XCTAssertNil(ChatsListViewModel.step([], from: nil, by: 1))
    }

    func testALoneRowStaysOpen() throws {
        let lone = try [item("a@example.org")]
        XCTAssertEqual(ChatsListViewModel.step(lone, from: try at("a@example.org"), by: 1)?.entry.jid, "a@example.org")
    }

    /// The same peer under two accounts is two rows, told apart by the owner.
    func testTheOwnerTellsRowsApart() throws {
        let rows = try [
            item("a@example.org", owner: "me@example.org"),
            item("a@example.org", owner: "work@example.org"),
            item("b@example.org", owner: "work@example.org")
        ]
        let next = ChatsListViewModel.step(rows, from: try at("a@example.org", owner: "work@example.org"), by: 1)
        XCTAssertEqual(next?.entry.jid, "b@example.org")
    }

    /// A room's row is stepped to by its address without `?join`.
    func testARoomIsReachedByItsAddress() throws {
        let rows = try [item("a@example.org"), item("hike@conf.example.org?join"), item("c@example.org")]
        let next = ChatsListViewModel.step(rows, from: try at("hike@conf.example.org"), by: 1)
        XCTAssertEqual(next?.entry.jid, "c@example.org")
    }
}
