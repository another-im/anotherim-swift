import Foundation
import XCTest
@testable import AnotherIM

// The host's mirror of libtacky's tags.tcl Matches: the cases are
// anotherim-js's ui/test/tag-filter.test.ts (themselves test_tags.tcl's),
// so the three sides stay in step.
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
}
