import XCTest
@testable import AnotherIM

/// The list's counts and rows from the backend's rows alone, without the model.
@MainActor
final class ChatListViewTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func item(_ jid: String, unread: Int = 0, mentions: Int = 0, muted: String = "", groups: [String] = []) -> ChatListItem {
        var object: [String: JSONValue] = [
            "jid": .string(jid), "kind": "chat", "source": "roster", "subscription": "both",
            "unread": .number(Double(unread)), "unread_mentions": .number(Double(mentions)),
            "last_activity": 1_796_000_000_000_000,
            "last_message": ["timestamp": 1_796_000_000_000_000, "jid": .string(jid), "id": "m", "content": ["type": "text", "body": "hi"]],
            "groups": .array(groups.map { .string($0) })
        ]
        if !muted.isEmpty {
            object["muted"] = true
            object["muted_until"] = .string(muted)
        }
        return ChatListItem(owner: owner, entry: ChatEntry(.object(object)))
    }

    private func rows(_ items: [ChatListItem]) -> [BareJID: [String: ChatListItem]] {
        [owner: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })]
    }

    func testTheBadgeLeavesOutMutedAndBlockedChats() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let soon = rfc3339(now.addingTimeInterval(3600))
        let tally = ChatListTally(rows: rows([
            item("ann@example.org", unread: 3),
            item("bob@example.org", unread: 2, mentions: 1, muted: soon),
            item("eve@example.org", unread: 5)
        ]), at: now) { jid, _ in jid == "eve@example.org" }
        XCTAssertEqual(tally.total, 3)
        XCTAssertEqual(tally.byThread.values.reduce(0, +), 3)
        XCTAssertTrue(tally.menuBar)
        XCTAssertEqual(tally.soonestMuteEnd.map { Int($0.timeIntervalSince(now)) }, 3600)
    }

    func testASearchLooksThroughEveryTabAndTheTabsCarryTheRosterGroups() {
        let all = rows([item("ann@example.org", unread: 1, groups: ["Work"]), item("bob@example.org")])
        func view(search: String, folder: String) -> ChatListView {
            ChatListView(ChatListView.Input(
                rows: all, search: search, folder: folder, workspaces: [.everything], workspace: ChatWorkspace.everythingID,
                now: Date(), isBlocked: { _, _ in false }, draftWords: { _ in "" }
            ))
        }
        let unread = view(search: "", folder: ChatListFolder.unreadID)
        XCTAssertEqual(unread.chats[owner]?.map(\.entry.bareJID), ["ann@example.org"])
        XCTAssertTrue(unread.folders.contains(ChatListFolder.rosterGroup("Work")))
        XCTAssertEqual(unread.folderCounts[ChatListFolder.unreadID], 1)

        let searching = view(search: " BOB ", folder: ChatListFolder.unreadID)
        XCTAssertEqual(searching.chats[owner]?.map(\.entry.bareJID), ["bob@example.org"], "a search ignores the tab")

        let gone = view(search: "", folder: "no-such-tab")
        XCTAssertEqual(gone.shownFolder, ChatListFolder.allID)
    }
}
