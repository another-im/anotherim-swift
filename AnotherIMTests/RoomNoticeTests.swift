import Foundation
import XCTest
@testable import AnotherIM

/// A members-only room's change in who belongs (libtacky 1.3.0
/// `muc_membership`) and a notice of a kind the app does not know: each a
/// centred line, never a bubble with no sender (anotherim-js f78d735ef; the
/// user's "glados@another.im joined", 2026-11-24).
final class RoomNoticeTests: XCTestCase {
    private let base: Int64 = 1_760_000_000_000_000

    private func membership(_ offset: Int64, _ content: [String: JSONValue]) -> TackyMessage {
        var fields = content
        fields["type"] = "muc_membership"
        return TackyMessage([
            "timestamp": .number(Double(base + offset)), "chat_jid": "room@conf", "from_jid": "", "is_outgoing": false,
            "content": .object(fields)
        ])
    }

    private func text(_ offset: Int64, nick: String) -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(base + offset)), "from_jid": .string("room@conf/\(nick)"), "nick": .string(nick),
            "content": ["type": "text", "body": "x"]
        ])
    }

    private func kinds(_ items: [ChatScreenItem]) -> [String] {
        items.compactMap { item -> String? in
            switch item {
            case .message: return "message"
            case .unreadableRun: return "run"
            case .notice: return "notice"
            case .daySeparator: return nil
            case .newMessages: return "new"
            case .unreadableAbove: return "above"
            }
        }
    }

    private func noticeText(_ row: TackyMessage) -> String? {
        for item in ChatScreenLayout.buildItems([row], isGroupChat: true) {
            if case .notice(let notice) = item { return notice.text }
        }
        return nil
    }

    func testAMembershipRowIsANoticeNotABubble() {
        let row = membership(1, ["kind": "joined", "nick": "", "jid": "glados@another.im", "body": "glados@another.im joined"])
        XCTAssertEqual(row.content?.type, .mucMembership)
        XCTAssertTrue(row.isNotice)
        let items = ChatScreenLayout.buildItems([text(0, nick: "ann"), row, text(2, nick: "ann")], isGroupChat: true)
        XCTAssertEqual(kinds(items), ["message", "notice", "message"])
    }

    func testTheLineNamesThePersonAsLibtackyDoes() {
        // libtacky's name first (the roster's name, else the nick, else XEP-0172 or vCard).
        XCTAssertEqual(noticeText(membership(1, ["kind": "joined", "name": "GLaDOS", "nick": "gla", "jid": "glados@another.im", "body": "GLaDOS joined"])), "GLaDOS joined")
        // An older libtacky without `name`: the nick, else the JID's local part.
        XCTAssertEqual(noticeText(membership(1, ["kind": "left", "nick": "mira", "jid": "mira@example.org", "body": "mira left"])), "mira left")
        XCTAssertEqual(noticeText(membership(1, ["kind": "joined", "nick": "", "jid": "glados@another.im", "body": "glados@another.im joined"])), "glados joined")
        XCTAssertEqual(noticeText(membership(1, ["kind": "removed", "nick": "troll", "jid": "", "body": "troll was removed"])), "troll was removed")
        XCTAssertEqual(noticeText(membership(1, ["kind": "banned", "nick": "troll", "jid": "", "body": "troll was banned"])), "troll was banned")
        XCTAssertEqual(noticeText(membership(1, ["kind": "renamed", "nick": "mira", "new_nick": "Mirabel", "jid": "", "body": "mira is now Mirabel"])), "mira is now Mirabel")
        // A nick change reads by the nicks, whatever libtacky calls the person (1.3.0-rc4).
        XCTAssertEqual(noticeText(membership(1, ["kind": "renamed", "name": "Carol", "nick": "carol", "new_nick": "Caz", "jid": "carol@example.org", "body": "carol is now Caz"])), "carol is now Caz")
    }

    func testAKindNotKnownHereIsLibtackysLine() {
        XCTAssertEqual(noticeText(membership(1, ["kind": "moved", "nick": "ann", "body": "ann moved to another room"])), "ann moved to another room")
        XCTAssertEqual(noticeText(membership(1, ["kind": "joined", "nick": "", "jid": "", "body": "Someone joined"])), "Someone joined")
    }

    func testANoticeOfAnUnknownTypeIsALineWithItsBody() {
        for type in ["room_moved", "mtproto_ttl", "ephemeral_timer", "mls_channel", "mls_stranger"] {
            let row = TackyMessage(["timestamp": 1, "from_jid": "", "content": ["type": .string(type), "body": "The room moved"]])
            XCTAssertTrue(row.isUnknownNotice, type)
            XCTAssertTrue(row.isNotice, type)
            XCTAssertEqual(noticeText(row), "The room moved", type)
        }
    }

    func testOnlyARowNobodySentIsAnUnknownNotice() {
        // Someone wrote it: a bubble with the fallback text.
        XCTAssertFalse(TackyMessage(["timestamp": 1, "from_jid": "room@conf/ann", "content": ["type": "room_moved", "body": "x"]]).isNotice)
        // Ours.
        XCTAssertFalse(TackyMessage(["timestamp": 1, "from_jid": "", "is_outgoing": true, "content": ["type": "room_moved", "body": "x"]]).isNotice)
        // A poll or a gateway's service message is a sender's, even with from_jid empty.
        XCTAssertFalse(TackyMessage(["timestamp": 1, "from_jid": "", "content": ["type": "poll", "body": "x"]]).isNotice)
        XCTAssertFalse(TackyMessage(["timestamp": 1, "from_jid": "", "content": ["type": "service", "body": "x"]]).isNotice)
        // Kinds this app draws stay what they were.
        XCTAssertFalse(TackyMessage(["timestamp": 1, "from_jid": "", "content": ["type": "text", "body": "x"]]).isNotice)
        XCTAssertFalse(TackyMessage(["timestamp": 1, "from_jid": "", "content": ["type": "location", "body": "geo:1,2"]]).isNotice)
    }
}
