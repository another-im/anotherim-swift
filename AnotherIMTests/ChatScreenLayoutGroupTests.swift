import Foundation
import XCTest
@testable import AnotherIM

/// The history rows in a room (GROUPCHATS-SPEC.md §0, §3.5): stable ids,
/// rows that depend on the messages alone, one author's run grouped by who
/// wrote it -- never by the room's bare JID, which every author shares.
final class ChatScreenLayoutGroupTests: XCTestCase {
    private let base: Int64 = 1_760_000_000_000_000

    private func row(_ offset: Int64, nick: String, occupant: String = "", outgoing: Bool = false, body: String = "x") -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(base + offset)), "is_outgoing": .bool(outgoing),
            "from_jid": .string(outgoing ? "room@conf/me" : "room@conf/\(nick)"), "nick": .string(nick),
            "occupant_id": .string(occupant), "content": ["type": "text", "body": .string(body)]
        ])
    }

    private func configs(_ items: [ChatScreenItem]) -> [ChatMessageContainerItem.Config] {
        items.compactMap { if case .message(let container) = $0 { return container.config } else { return nil } }
    }

    /// The corners of one author's run, and an older row of that author arriving above: the old top row's
    /// corners change, the row itself compares equal, so the list neither reconfigures nor measures it.
    @MainActor
    func testAnOlderRowOfTheSameAuthorChangesOnlyTheCorners() {
        let three = [row(2, nick: "me", outgoing: true), row(3, nick: "me", outgoing: true), row(4, nick: "bob")]
        let before = ChatScreenLayout.buildItems(three, isGroupChat: true).filter { $0.message != nil }
        let joins = ChatBubbleJoins()
        joins.set(items: before)
        let top = joins.join(for: before[0].id)
        XCTAssertEqual(top.value, .init(above: false, below: true))
        XCTAssertEqual(joins.join(for: before[1].id).value, .init(above: true, below: false))
        XCTAssertEqual(joins.join(for: before[2].id).value, .init(above: false, below: false))

        let after = ChatScreenLayout.buildItems([row(1, nick: "me", outgoing: true)] + three, isGroupChat: true).filter { $0.message != nil }
        XCTAssertEqual(after[1], before[0], "a change of corners alone is no change of the row")
        joins.set(items: after)
        XCTAssertTrue(joins.join(for: after[1].id) === top, "the row's bubble keeps observing the same corners")
        XCTAssertEqual(top.value, .init(above: true, below: true))
    }

    /// the room under a bubble is its own row's: the author's next message landing below is a change of the row
    @MainActor
    func testTheAuthorsNextRowChangesTheRoomUnderTheLast() {
        let one = ChatScreenLayout.buildItems([row(1, nick: "bob")], isGroupChat: true).filter { $0.message != nil }
        let two = ChatScreenLayout.buildItems([row(1, nick: "bob"), row(2, nick: "bob")], isGroupChat: true).filter { $0.message != nil }
        XCTAssertNotEqual(two[0], one[0])
        XCTAssertLessThan(SharedStyle.Bubble.rowGap(joined: true), SharedStyle.Bubble.rowGap())
    }

    func testEachAuthorIsTheirOwnRunInARoom() {
        let messages = [row(1, nick: "ann"), row(2, nick: "ann"), row(3, nick: "bob"), row(4, nick: "ann")]
        let rows = configs(ChatScreenLayout.buildItems(messages, isGroupChat: true))
        XCTAssertEqual(rows.map(\.showsSenderName), [true, false, true, true])
        XCTAssertEqual(rows.map(\.showsAvatar), [false, true, true, true])
        XCTAssertEqual(rows.map(\.senderDisplayName), ["ann", "ann", "bob", "ann"])
        XCTAssertTrue(rows.allSatisfy(\.reservesAvatarSpace))
    }

    func testTheOccupantIDHoldsARunTogetherAcrossANickChange() {
        let messages = [row(1, nick: "ann", occupant: "o1"), row(2, nick: "anna", occupant: "o1"), row(3, nick: "ann", occupant: "o2")]
        let rows = configs(ChatScreenLayout.buildItems(messages, isGroupChat: true))
        XCTAssertEqual(rows.map(\.showsSenderName), [true, false, true], "same id, one run; another id with the old nick, a new one")
        XCTAssertEqual(rows.map(\.senderDisplayName), ["ann", "anna", "ann"], "each row keeps the nick it was sent under")
    }

    func testOurOwnRowsShowNoNameButTheirFootHasOurPicture() {
        let rows = configs(ChatScreenLayout.buildItems([row(1, nick: "me", outgoing: true), row(2, nick: "me", outgoing: true)], isGroupChat: true))
        XCTAssertEqual(rows.map(\.showsSenderName), [false, false])
        XCTAssertEqual(rows.map(\.showsAvatar), [false, true], "anotherim-js: ours at the foot of our run too")
    }

    func testANicklessRowIsNamedFromItsOccupantJID() {
        let message = TackyMessage(["timestamp": .number(Double(base)), "from_jid": "room@conf/Zed", "content": ["type": "text", "body": "x"]])
        XCTAssertEqual(configs(ChatScreenLayout.buildItems([message], isGroupChat: true)).first?.senderDisplayName, "Zed")
        XCTAssertEqual(ChatScreenLayout.senderKey(for: message, isGroupChat: true), "room@conf/Zed")
        let bare = TackyMessage(["timestamp": 1, "from_jid": "room@conf", "nick": "x"])
        XCTAssertEqual(ChatScreenLayout.senderKey(for: bare, isGroupChat: true), "nick:x", "a row with no resource falls back on its nick")
    }

    func testAOneToOneChatStillGroupsByTheBareJID() {
        let one = TackyMessage(["timestamp": .number(Double(base + 1)), "from_jid": "ann@x/phone", "content": ["type": "text", "body": "a"]])
        let two = TackyMessage(["timestamp": .number(Double(base + 2)), "from_jid": "ann@x/laptop", "content": ["type": "text", "body": "b"]])
        XCTAssertEqual(ChatScreenLayout.senderKey(for: one, isGroupChat: false), "ann@x")
        XCTAssertEqual(ChatScreenLayout.senderKey(for: one, isGroupChat: false), ChatScreenLayout.senderKey(for: two, isGroupChat: false))
        let rows = configs(ChatScreenLayout.buildItems([one, two], isGroupChat: false))
        XCTAssertEqual(rows.map(\.showsSenderName), [false, false], "no names in a 1:1")
        XCTAssertEqual(rows.map(\.senderDisplayName), ["ann", "ann"])
    }

    // MARK: §0 -- what ScrollEngine leans on

    func testRowsDependOnTheMessagesAlone() {
        let messages = (0 ..< 20).map { (index: Int) -> TackyMessage in
            let ann = index % 3 == 0
            return row(Int64(index) * 1_000_000, nick: ann ? "ann" : "bob", occupant: ann ? "a" : "b")
        }
        XCTAssertEqual(ChatScreenLayout.buildItems(messages, isGroupChat: true), ChatScreenLayout.buildItems(messages, isGroupChat: true))
    }

    func testIdsAreStableAsRowsArriveAndChange() {
        var messages = [row(1, nick: "ann"), row(2, nick: "bob")]
        let before = ChatScreenLayout.buildItems(messages, isGroupChat: true).map(\.id)
        messages.append(row(3, nick: "ann"))
        let after = ChatScreenLayout.buildItems(messages, isGroupChat: true).map(\.id)
        XCTAssertEqual(Array(after.prefix(before.count)), before, "an arrival at the tail moves no id")
        XCTAssertEqual(after.last, ChatScreenItem.messageID(base + 3))

        // An invite card settled, a tombstone: the same row, the same id.
        var edited = messages
        edited[1] = TackyMessage(edited[1].raw.objectValue.merging(["retracted": true, "content": .null]) { _, new in new }.asJSON)
        XCTAssertEqual(ChatScreenLayout.buildItems(edited, isGroupChat: true).map(\.id), after)
    }

    func testOlderRowsArePrependsAndNewerOnesAppends() {
        let page = [row(10, nick: "a"), row(11, nick: "b")]
        let older = [row(5, nick: "c")] + page
        let newer = page + [row(12, nick: "d")]
        let source = ChatScreenLayout.buildItems(page, isGroupChat: true)
        let prepended = ScrollEngineDiff.compute(old: source, new: ChatScreenLayout.buildItems(older, isGroupChat: true))
        XCTAssertEqual(prepended.inserts, [1], "same day: the separator stays first, the page goes in under it")
        XCTAssertEqual(prepended.deletes, [])
        XCTAssertEqual(prepended.reconfigures, [], "the rows of the page are drawn as they were")
        let appended = ScrollEngineDiff.compute(old: source, new: ChatScreenLayout.buildItems(newer, isGroupChat: true))
        XCTAssertEqual(appended.inserts, [3])
        XCTAssertTrue(appended.isAppendOnly)
    }
}

private extension Dictionary where Key == String, Value == JSONValue {
    var asJSON: JSONValue { .object(self) }
}
