import Foundation
import XCTest
@testable import AnotherIM

// The cases are anotherim-js's ui/test/tag-filter.test.ts and those of
// libtacky's test_tags.tcl (gone with tags.tcl in 1.3.0-rc8), so the hosts
// stay in step.
final class ChatListTagFilterTests: XCTestCase {
    private let account = "ann@another.im"

    private func row(_ jid: String, _ extra: [String: JSONValue] = [:]) -> ChatEntry {
        var fields: [String: JSONValue] = [
            "jid": .string(jid), "groupchat": false, "kind": "chat", "unread": 0, "unread_mentions": 0, "groups": []
        ]
        fields.merge(extra) { $1 }
        return ChatEntry(.object(fields))
    }

    private var alice: ChatEntry { row("alice@example.com", ["groups": ["Friends"]]) }
    private var bob: ChatEntry { row("bob@example.org", ["groups": ["Work"], "muted": 1, "muted_until": "never"]) }
    private var carol: ChatEntry { row("carol@example.com", ["groups": ["Work", "Friends"], "unread": 2]) }
    private var room: ChatEntry { row("room@muc.example.com?join", ["kind": "muc", "groupchat": true]) }
    private var rows: [ChatEntry] { [alice, bob, carol, room] }

    private func shown(_ filter: JSONValue, in rows: [ChatEntry]? = nil) -> [String] {
        (rows ?? self.rows).filter { ChatListTagFilter.Compiled(filter).matches(row: $0, account: account) }.map(\.jid)
    }

    func testEveryChatForNoFilterAndTheSelectorsAreAnded() {
        XCTAssertEqual(shown([:]), rows.map(\.jid))
        XCTAssertEqual(shown(["kind": "chat", "groups": ["Work"]]), ["bob@example.org", "carol@example.com"])
        XCTAssertEqual(shown(["jid": "*@example.com"]), ["alice@example.com", "carol@example.com"])
        XCTAssertEqual(shown(["unread": true]), ["carol@example.com"])
        XCTAssertEqual(shown(["muted": false, "kind": "chat"]), ["alice@example.com", "carol@example.com"])
    }

    func testChosenChatsAloneWhenNoSelectorPicksOthersARoomByItsBareJID() {
        XCTAssertEqual(shown(["chats": ["bob@example.org", "room@muc.example.com"]]), ["bob@example.org", "room@muc.example.com?join"])
        XCTAssertEqual(shown(["chats": ["nobody@example.com"]]), [])
    }

    func testAChosenChatBesideTheOnesTheSelectorsPick() {
        XCTAssertEqual(shown(["kind": "muc", "chats": ["alice@example.com"]]), ["alice@example.com", "room@muc.example.com?join"])
    }

    func testExcludedNeverAndAChosenChatMutedOrReadLeftOutWhenTheTagSaysSo() {
        XCTAssertEqual(shown(["kind": "chat", "exclude": ["alice@example.com"]]), ["bob@example.org", "carol@example.com"])
        XCTAssertEqual(shown(["chats": ["alice@example.com"], "exclude": ["alice@example.com"]]), [])
        XCTAssertEqual(shown(["chats": ["alice@example.com", "bob@example.org"], "muted": false]), ["alice@example.com"])
        XCTAssertEqual(shown(["chats": ["alice@example.com", "carol@example.com"], "unread": true]), ["carol@example.com"])
        XCTAssertEqual(shown(["exclude": ["bob@example.org"]]), ["alice@example.com", "carol@example.com", "room@muc.example.com?join"])
    }

    func testTheAccountNarrowsChosenChatsToo() {
        XCTAssertEqual(shown(["accounts": ["other@example.net"], "chats": ["alice@example.com"]]), [])
        XCTAssertEqual(shown(["accounts": [.string(account)], "chats": ["alice@example.com"]]), ["alice@example.com"])
    }

    func testAKeyItDoesNotKnowIsIgnoredAsTheBackendDoes() {
        XCTAssertEqual(shown(["someday": "x"]), rows.map(\.jid))
        XCTAssertEqual(shown(["kind": "chat", "someday": ["x"]]), ["alice@example.com", "bob@example.org", "carol@example.com"])
    }

    func testATimedMuteThatEndedIsNotMuted() {
        let ended = row("dan@example.com", ["muted": true, "muted_until": "2020-01-01T00:00:00Z"])
        XCTAssertEqual(shown(["muted": false], in: [ended]), ["dan@example.com"])
    }

    // MARK: - The host key `online` (the tag editor's "Offline contacts")

    private var presenceRows: [ChatEntry] {
        [
            row("on@example.com", ["presence": "away"]),
            row("off@example.com", ["presence": "offline"]),
            row("never@example.com"),
            room,
            row("room@muc.example.com/nick", ["pm": true]),
            row(account, ["self": 1])
        ]
    }

    func testOnlineKeepsOnlineContactsAndLeavesRoomsPrivateChatsAndTheSelfChatAlone() {
        XCTAssertEqual(
            shown(["online": true], in: presenceRows),
            ["on@example.com", "room@muc.example.com?join", "room@muc.example.com/nick", account]
        )
    }

    func testOnlineNarrowsNothingWhileFalseOrAbsentAndReadsATclBooleanWord() {
        XCTAssertEqual(shown(["online": false], in: presenceRows), presenceRows.map(\.jid))
        XCTAssertEqual(shown([:], in: presenceRows), presenceRows.map(\.jid))
        XCTAssertEqual(shown(["online": "1"], in: presenceRows), shown(["online": true], in: presenceRows))
    }

    func testOnlineHoldsForAChosenChatTooAndGoesWithTheOtherKeys() {
        XCTAssertEqual(shown(["online": true, "chats": ["off@example.com", "on@example.com"]], in: presenceRows), ["on@example.com"])
        XCTAssertEqual(
            shown(["online": true, "kind": "chat"], in: presenceRows),
            ["on@example.com", "room@muc.example.com/nick", account]
        )
    }

    func testAChatIsKeyedAsTheListsNameItAndAGlobReadsAsTcl() {
        XCTAssertEqual(ChatListTagFilter.chatKey("Room@MUC.example.com?join"), "room@muc.example.com")
        XCTAssertTrue(ChatListTagFilter.globMatches("a?c*", "ABCdef"))
        XCTAssertTrue(ChatListTagFilter.globMatches("[x]@*", "[x]@odd.example"))
        XCTAssertTrue(ChatListTagFilter.globMatches("*@conference.*", "team@conference.example.org"))
        XCTAssertFalse(ChatListTagFilter.globMatches("alice@*", "malice@example.org"))
        XCTAssertFalse(ChatListTagFilter.globMatches("a?", "a"))
    }

    func testAFilterCompiledOnceReadsItsListsAndPatternWhateverTheirCase() {
        let filter = ChatListTagFilter.Compiled([
            "exclude": ["ALICE@Example.com"], "chats": ["Room@MUC.example.com"], "jid": "*@EXAMPLE.COM", "groups": ["Work", "Friends"]
        ])
        XCTAssertEqual(rows.filter { filter.matches(row: $0, account: account) }.map(\.jid), ["carol@example.com", "room@muc.example.com?join"])
        XCTAssertEqual(shown(["groups": ["work"]]), [], "a roster group is matched as it is written")
    }

    // MARK: - The kind keys bot and channel (anotherim-js #84, libtacky 1.2.0-beta5)

    private var kindRows: [ChatEntry] {
        [
            alice,
            row("weather@telegram.example", ["bot": true]),
            row("mari@telegram.example", ["bot": false]),
            room,
            row("-100@telegram.example", ["kind": "muc", "groupchat": true, "channel": true]),
            row("-200@telegram.example", ["kind": "muc", "groupchat": true, "channel": false])
        ]
    }

    func testPeopleBotsGroupsAndChannelsEachPickTheirOwnRows() {
        XCTAssertEqual(shown(["kind": "chat", "bot": false], in: kindRows), ["alice@example.com", "mari@telegram.example"])
        XCTAssertEqual(shown(["kind": "chat", "bot": true], in: kindRows), ["weather@telegram.example"])
        XCTAssertEqual(shown(["kind": "muc", "channel": false], in: kindRows), ["room@muc.example.com?join", "-200@telegram.example"])
        XCTAssertEqual(shown(["kind": "muc", "channel": true], in: kindRows), ["-100@telegram.example"])
    }

    func testTheKindKeysAreEitherWhileAbsent() {
        XCTAssertEqual(shown(["kind": "chat"], in: kindRows), ["alice@example.com", "weather@telegram.example", "mari@telegram.example"])
        XCTAssertEqual(shown(["kind": "muc"], in: kindRows), ["room@muc.example.com?join", "-100@telegram.example", "-200@telegram.example"])
    }

    func testTheKindKeysReadATclBooleanWord() {
        XCTAssertEqual(shown(["bot": "1"], in: kindRows), ["weather@telegram.example"])
        XCTAssertEqual(shown(["channel": "yes"], in: kindRows), ["-100@telegram.example"])
        XCTAssertEqual(
            shown(["bot": "0", "channel": "0"], in: kindRows),
            ["alice@example.com", "mari@telegram.example", "room@muc.example.com?join", "-200@telegram.example"]
        )
    }

    func testTheKindKeysAreSelectors() {
        XCTAssertEqual(
            shown(["kind": "chat", "bot": true, "chats": ["alice@example.com"]], in: kindRows),
            ["alice@example.com", "weather@telegram.example"]
        )
        XCTAssertEqual(shown(["channel": true, "chats": ["room@muc.example.com"]], in: kindRows), ["room@muc.example.com?join", "-100@telegram.example"])
        // bot false is a selector too: present, it picks the non-bots beside the chosen chat.
        XCTAssertEqual(shown(["bot": false, "chats": ["weather@telegram.example"]], in: kindRows), kindRows.map(\.jid))
        // Neither key with a value: chosen chats alone, as before.
        XCTAssertEqual(shown(["bot": "", "chats": ["weather@telegram.example"]], in: kindRows), ["weather@telegram.example"])
    }

    func testTheKindKeysHoldAfterExcludeUnreadAndMuted() {
        XCTAssertEqual(shown(["kind": "chat", "bot": true, "exclude": ["weather@telegram.example"]], in: kindRows), [])
        XCTAssertEqual(shown(["bot": true, "unread": true], in: kindRows), [])
    }

    // MARK: - Workspace rules (test_tags.tcl's tags-ws-match-*, tags-cat-match, tags-match-pick-accounts)

    private let other = "ann@work.example"

    private func matches(_ filter: JSONValue, _ row: ChatEntry, on acc: String? = nil) -> Bool {
        ChatListTagFilter.Compiled(filter).matches(row: row, account: acc ?? account)
    }

    func testAChatMarkedUnreadIsUnread() {
        let marked = row("dan@example.com", ["marked_unread": true])
        XCTAssertEqual(shown(["unread": true], in: [alice, carol, marked]), ["carol@example.com", "dan@example.com"])
        XCTAssertEqual(shown(["unread": false], in: [alice, carol, marked]), ["alice@example.com"])
    }

    func testTheKindOfChat() {
        let types = [
            row("a@x", ["kind": "secret"]), row("a@x/e2e-1", ["kind": "mtproto"]), row("r.dev@m2", ["kind": "muc", "mux_room": "r@m2"]),
            row("c@x", ["kind": "muc", "channel": true]), row("g@x", ["kind": "muc"]), row("b@x", ["bot": true]), row("p@x")
        ].map(ChatListTagFilter.chatType)
        XCTAssertEqual(types, ["secret", "secret", "rooms", "channels", "groups", "bots", "people"])
    }

    func testAnAccountFirstThenLeftOutThenAddedThenKindsAndDomains() {
        let filter: JSONValue = [
            "accounts": [.string(account)], "exclude": ["left@corp.example"], "chats": ["bot@gw.example"],
            "types": ["people"], "skip_types": ["bots"], "domains": ["corp.example"], "skip_domains": ["spam.corp.example"]
        ]
        let rows = [
            row("alice@corp.example"), row("left@corp.example"), row("bot@gw.example", ["bot": true]), row("bot2@corp.example", ["bot": true]),
            row("eve@other.example"), row("room@corp.example?join", ["kind": "muc"]), row("x@spam.corp.example")
        ]
        XCTAssertEqual(shown(filter, in: rows), ["alice@corp.example", "bot@gw.example"])
        XCTAssertFalse(matches(filter, rows[0], on: other))

        let skip: JSONValue = ["skip_accounts": [.string(account)], "chats": ["bot@gw.example"]]
        XCTAssertFalse(matches(skip, rows[2]))
        XCTAssertTrue(matches(skip, rows[2], on: other))
    }

    func testDomainsTakeTheirSubdomainsAndKindsAreAnyOfThem() {
        let hosts = ["corp.example", "a@corp.example", "a@eu.corp.example", "a@notcorp.example"].map { row($0) }
        XCTAssertEqual(shown(["domains": ["*.corp.example"]], in: hosts), ["corp.example", "a@corp.example", "a@eu.corp.example"])
        XCTAssertEqual(shown(["domains": ["corp.example"]], in: hosts), ["corp.example", "a@corp.example"])
        XCTAssertEqual(shown(["skip_domains": ["*.corp.example"]], in: hosts), ["a@notcorp.example"])
        XCTAssertEqual(shown(["domains": "corp.example EU.corp.example"], in: hosts), ["corp.example", "a@corp.example", "a@eu.corp.example"])

        let kinds = [row("g@x", ["kind": "muc"]), row("c@x", ["kind": "muc", "channel": true]), row("alice@x"), row("bob@x")]
        XCTAssertEqual(shown(["types": ["groups", "channels"]], in: kinds), ["g@x", "c@x"])
        XCTAssertEqual(shown(["types": ["groups"], "chats": ["alice@x"]], in: kinds), ["g@x", "alice@x"])
        XCTAssertEqual(shown(["skip_types": ["people"]], in: kinds), ["g@x", "c@x"])
    }

    func testAPickHoldsOnlyOnItsAccounts() {
        let chosen: JSONValue = ["chats": ["alice@example.com", "room@muc.example.com"], "chat_accounts": ["alice@example.com": [.string(account)]]]
        XCTAssertTrue(matches(chosen, alice))
        XCTAssertTrue(matches(chosen, alice, on: "ANN@another.im/x"))
        XCTAssertFalse(matches(chosen, alice, on: other))
        XCTAssertTrue(matches(chosen, room))
        XCTAssertTrue(matches(chosen, room, on: other))

        let beside: JSONValue = ["kind": "muc", "chats": ["alice@example.com"], "chat_accounts": ["alice@example.com": [.string(other)]]]
        XCTAssertFalse(matches(beside, alice))
        XCTAssertTrue(matches(beside, alice, on: other))
        XCTAssertTrue(matches(beside, room))

        let excluded: JSONValue = ["exclude": ["room@muc.example.com"], "exclude_accounts": ["room@muc.example.com": [.string(other)]]]
        XCTAssertTrue(matches(excluded, room))
        XCTAssertFalse(matches(excluded, room, on: other))
    }

    func testAnOlderHostsPickedOnReadsTheSame() {
        let chosen: JSONValue = ["chats": ["bob@example.org"], "picked_on": ["chats": ["bob@example.org": [.string(other)]]]]
        XCTAssertFalse(matches(chosen, bob))
        XCTAssertTrue(matches(chosen, bob, on: other))
        let excluded: JSONValue = ["kind": "chat", "exclude": ["bob@example.org"], "picked_on": ["exclude": ["bob@example.org": [.string(other)]]]]
        XCTAssertTrue(matches(excluded, bob))
        XCTAssertFalse(matches(excluded, bob, on: other))
    }

    func testACategoryRuleTakesItsRoomsChannelsAsChosenChats() {
        func channel(_ jid: String, _ category: JSONValue, room: String = "desk@mux.example.com", unread: JSONValue = 0) -> ChatEntry {
            row("\(jid)@mux.example.com?join", ["kind": "muc", "groupchat": true, "mux_room": .string(room), "mux_category": category, "unread": unread])
        }
        let rows = [
            channel("t1", "New"), channel("t2", "In progress"), channel("t3", "Archive"), channel("t4", ""), channel("t5", .null),
            channel("desk", "Text"), channel("o1", "New", room: "other@mux.example.com"), row("alice@example.com")
        ]
        let rules: JSONValue = [["acc": .string(account), "room": "desk@mux.example.com", "categories": ["New", "In progress"]]]
        let taken = ["t1@mux.example.com?join", "t2@mux.example.com?join"]
        XCTAssertEqual(shown(["room_categories": rules], in: rows), taken)
        XCTAssertFalse(matches(["room_categories": rules], rows[0], on: other))
        XCTAssertFalse(matches(["room_categories": rules, "exclude": ["t1@mux.example.com"]], rows[0]))
        XCTAssertFalse(matches(["room_categories": rules, "unread": true], rows[0]))
        XCTAssertTrue(matches(["room_categories": rules, "unread": true], channel("t1", "New", unread: 2)))
        XCTAssertEqual(shown(["room_categories": rules, "types": ["people"]], in: rows), taken + ["alice@example.com"])
    }
}
