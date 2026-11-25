import XCTest
@testable import AnotherIM

// the workspace rule matched in the app, case for case as libtacky's tests/client/test_tags.tcl
// (v1.3.0-rc4) checks `Matches`: a difference here is a workspace that shows other chats than libtacky's
final class ChatWorkspaceMatchTests: XCTestCase {
    private let acc = "me@example.com"
    private let acc2 = "other@example.com"

    private func entry(_ fields: [String: JSONValue]) -> ChatEntry {
        ChatEntry(.object(fields))
    }

    private func matches(_ filter: JSONValue, _ fields: [String: JSONValue], account: String? = nil) -> Bool {
        ChatWorkspaceMatch.matches(filter, row: entry(fields), account: account ?? acc)
    }

    // tags-ws-chat-type
    func testTheKindOfChat() {
        let rows: [[String: JSONValue]] = [
            ["jid": "a@x", "kind": "secret"], ["jid": "a@x/e2e-1", "kind": "mtproto"],
            ["jid": "r.dev@m2", "kind": "muc", "mux_room": "r@m2"],
            ["jid": "c@x", "kind": "muc", "channel": true], ["jid": "g@x", "kind": "muc"], ["jid": "g@x?join", "kind": "mix"],
            ["jid": "b@x", "kind": "chat", "bot": true], ["jid": "p@x", "kind": "chat"], ["jid": "p@x"]
        ]
        XCTAssertEqual(
            rows.map { ChatWorkspaceMatch.chatType(entry($0)) },
            ["secret", "secret", "rooms", "channels", "groups", "groups", "bots", "people", "people"]
        )
    }

    // tags-ws-match-precedence
    func testAccountsThenLeftOutThenChosenThenKindsAndDomains() {
        let filter: JSONValue = [
            "accounts": [.string(acc)], "exclude": ["left@corp.example"], "chats": ["bot@gw.example"],
            "types": ["people"], "skip_types": ["bots"], "domains": ["corp.example"], "skip_domains": ["spam.corp.example"]
        ]
        let rows: [[String: JSONValue]] = [
            ["jid": "alice@corp.example", "kind": "chat"],
            ["jid": "left@corp.example", "kind": "chat"],
            ["jid": "bot@gw.example", "kind": "chat", "bot": true],
            ["jid": "bot2@corp.example", "kind": "chat", "bot": true],
            ["jid": "eve@other.example", "kind": "chat"],
            ["jid": "room@corp.example?join", "kind": "muc"],
            ["jid": "x@spam.corp.example", "kind": "chat"]
        ]
        XCTAssertEqual(rows.map { matches(filter, $0) }, [true, false, true, false, false, false, false])
        XCTAssertFalse(matches(filter, ["jid": "alice@corp.example", "kind": "chat"], account: acc2))
        let skip: JSONValue = ["skip_accounts": [.string(acc)], "chats": ["bot@gw.example"]]
        XCTAssertFalse(matches(skip, ["jid": "bot@gw.example", "kind": "chat"]))
        XCTAssertTrue(matches(skip, ["jid": "bot@gw.example", "kind": "chat"], account: acc2))
    }

    // tags-ws-match-domains-and-types
    func testDomainsTakeSubdomainsAndTypesAreAnyOf() {
        let sub: JSONValue = ["domains": ["*.corp.example"]]
        XCTAssertEqual(
            ["corp.example", "a@corp.example", "a@eu.corp.example", "a@notcorp.example"].map { matches(sub, ["jid": .string($0), "kind": "chat"]) },
            [true, true, true, false]
        )
        let two: JSONValue = ["types": ["groups", "channels"]]
        XCTAssertEqual(
            [["jid": "g@x", "kind": "muc"], ["jid": "c@x", "kind": "muc", "channel": true], ["jid": "p@x", "kind": "chat"]].map { matches(two, $0) },
            [true, true, false]
        )
        let beside: JSONValue = ["types": ["groups"], "chats": ["alice@x.example"]]
        XCTAssertEqual(
            [["jid": "alice@x.example", "kind": "chat"], ["jid": "g@x", "kind": "muc"], ["jid": "bob@x", "kind": "chat"]].map { matches(beside, $0) },
            [true, true, false]
        )
    }

    // tags-cat-match
    func testCategoryRulesTakeAMuxRoomsChannelsUnderTheirHeadings() {
        let desk = "desk@mux.example.com"
        let rules: JSONValue = [["acc": .string(acc), "room": .string(desk), "categories": ["New", "In progress"]]]
        let rows: [[String: JSONValue]] = [
            ["jid": "t1@mux.example.com?join", "kind": "muc", "mux_room": .string(desk), "mux_category": "New"],
            ["jid": "t2@mux.example.com?join", "kind": "muc", "mux_room": .string(desk), "mux_category": "In progress"],
            ["jid": "t3@mux.example.com?join", "kind": "muc", "mux_room": .string(desk), "mux_category": "Archive"],
            ["jid": "t4@mux.example.com?join", "kind": "muc", "mux_room": .string(desk), "mux_category": ""],
            ["jid": "t5@mux.example.com?join", "kind": "muc", "mux_room": .string(desk)],
            ["jid": .string("\(desk)?join"), "kind": "muc", "mux_room": .string(desk), "mux_category": "Text"],
            ["jid": "o1@mux.example.com?join", "kind": "muc", "mux_room": "other@mux.example.com", "mux_category": "New"],
            ["jid": "alice@example.com", "kind": "chat"]
        ]
        let alone: JSONValue = ["room_categories": rules]
        XCTAssertEqual(rows.map { matches(alone, $0) }, [true, true, false, false, false, false, false, false])
        XCTAssertFalse(matches(alone, rows[0], account: acc2))
        XCTAssertFalse(matches(["room_categories": rules, "exclude": ["t1@mux.example.com"]], rows[0]))
        var quiet = rows[0]
        quiet["unread"] = 0
        XCTAssertFalse(matches(["room_categories": rules, "unread": true], quiet))
        quiet["unread"] = 2
        XCTAssertTrue(matches(["room_categories": rules, "unread": true], quiet))
        let beside: JSONValue = ["room_categories": rules, "types": ["people"]]
        XCTAssertEqual(rows.map { matches(beside, $0) }, [true, true, false, false, false, false, false, true])
    }

    // tags-match-pick-accounts
    func testAChosenOrLeftOutChatHoldsOnTheAccountsItNames() {
        let row: [String: JSONValue] = ["jid": "alice@example.com", "kind": "chat", "unread": 0]
        let room: [String: JSONValue] = ["jid": "room@muc.example.com?join", "kind": "muc", "unread": 0]
        let chosen: JSONValue = [
            "chats": ["alice@example.com", "room@muc.example.com"],
            "chat_accounts": ["alice@example.com": [.string(acc)]]
        ]
        let besides: JSONValue = ["kind": "muc", "chats": ["alice@example.com"], "chat_accounts": ["alice@example.com": [.string(acc2)]]]
        let excluded: JSONValue = ["exclude": ["room@muc.example.com"], "exclude_accounts": ["room@muc.example.com": [.string(acc2)]]]
        XCTAssertEqual(
            [
                matches(chosen, row), matches(chosen, row, account: "ME@example.com/x"), matches(chosen, row, account: acc2),
                matches(chosen, room), matches(chosen, room, account: acc2),
                matches(besides, row), matches(besides, row, account: acc2), matches(besides, room),
                matches(excluded, room), matches(excluded, room, account: acc2)
            ],
            [true, true, false, true, true, false, true, true, true, false]
        )
    }

    // tags-match-chosen-chats-alone, tags-match-exclude-wins
    func testChosenChatsAloneAndLeftOutWins() {
        let rows: [[String: JSONValue]] = [
            ["jid": "alice@example.com", "kind": "chat"],
            ["jid": "bob@example.org", "kind": "chat", "muted": true],
            ["jid": "carol@example.com", "kind": "chat", "unread": 1]
        ]
        func shown(_ filter: JSONValue) -> [String] {
            rows.filter { matches(filter, $0) }.map { $0["jid"]?.stringValue ?? "" }
        }
        XCTAssertEqual(shown(["chats": ["bob@example.org"]]), ["bob@example.org"])
        XCTAssertEqual(shown(["chats": ["nobody@example.com"]]), [])
        XCTAssertEqual(shown(["kind": "chat", "exclude": ["alice@example.com"]]), ["bob@example.org", "carol@example.com"])
        XCTAssertEqual(shown(["chats": ["alice@example.com"], "exclude": ["alice@example.com"]]), [])
        XCTAssertEqual(shown(["chats": ["alice@example.com", "bob@example.org"], "muted": false]), ["alice@example.com"])
        XCTAssertEqual(shown(["chats": ["alice@example.com", "carol@example.com"], "unread": true]), ["carol@example.com"])
        XCTAssertEqual(shown(["exclude": ["bob@example.org"]]), ["alice@example.com", "carol@example.com"])
    }

    // tags-match-unread-counts-a-chat-marked-unread
    func testAChatMarkedUnreadCountsAsUnread() {
        let marked: [String: JSONValue] = ["jid": "alice@example.com", "marked_unread": true]
        let read: [String: JSONValue] = ["jid": "carol@example.com"]
        XCTAssertTrue(matches(["unread": true], marked))
        XCTAssertFalse(matches(["unread": false], marked))
        XCTAssertTrue(matches(["unread": false], read))
    }

    // tags-match-jid-glob-edges
    func testTheAddressGlob() {
        let rows = ["alice@example.com", "bob@example.org", "a\\40b@gw.example", "[x]@odd.example", "room@conference.example.com?join"]
        func shown(_ glob: String) -> [String] {
            rows.filter { matches(["jid": .string(glob)], ["jid": .string($0)]) }
        }
        XCTAssertEqual(shown("alice@*"), ["alice@example.com"])
        XCTAssertEqual(shown("*@conference.*"), ["room@conference.example.com?join"])
        XCTAssertEqual(shown("?ob@example.org"), ["bob@example.org"])
        XCTAssertEqual(shown("*@EXAMPLE.COM"), ["alice@example.com"])
        XCTAssertEqual(shown("room@conference.example.com"), ["room@conference.example.com?join"])
        XCTAssertEqual(shown("*?join"), [])
        XCTAssertEqual(shown("example.com"), [])
        XCTAssertEqual(shown("a\\40b@*"), ["a\\40b@gw.example"])
        XCTAssertEqual(shown("[ab]*"), [])
        XCTAssertEqual(shown("[x]@*"), ["[x]@odd.example"])
    }

    // tags-match-group-edges
    func testContactGroupsAreAnyOfComparedExactly() {
        let rows: [[String: JSONValue]] = [
            ["jid": "alice@example.com", "groups": ["My Friends"]],
            ["jid": "bob@example.org", "groups": ["Work"]],
            ["jid": "carol@example.com"],
            ["jid": "room@muc.example.com?join", "kind": "muc"]
        ]
        func shown(_ groups: [JSONValue]) -> [String] {
            rows.filter { matches(["groups": .array(groups)], $0) }.map { $0["jid"]?.stringValue ?? "" }
        }
        XCTAssertEqual(shown(["My Friends"]), ["alice@example.com"])
        XCTAssertEqual(shown(["work"]), [])
        XCTAssertEqual(shown(["Work", "My Friends"]), ["alice@example.com", "bob@example.org"])
        XCTAssertEqual(shown(["MyFriends"]), [])
    }

    func testAnEmptyFilterIsEveryChat() {
        XCTAssertTrue(matches([:], ["jid": "alice@example.com"]))
        XCTAssertTrue(matches(.null, ["jid": "room@muc.example.com?join", "kind": "muc"]))
    }
}
