import Foundation
import XCTest
@testable import AnotherIM

/// `RoomMentions` (GROUPCHATS-SPEC.md §3.5): code-point offsets, which `@nick`
/// counts as a mention, the composer's autocomplete, and the incoming tint.
final class RoomMentionsTests: XCTestCase {
    private let room = "room@conf.example"

    // MARK: Offsets

    func testOffsetsAreCodePointsNotUTF16OrGraphemes() throws {
        // 👍🏽 is two scalars (one grapheme, four UTF-16 units); 🇷🇺 two scalars (one grapheme).
        let body = "👍🏽🇷🇺 @Anna"
        let mentions = RoomMentions.mentions(in: body, room: room, nicks: ["Anna"])
        XCTAssertEqual(mentions.count, 1)
        let mention = try XCTUnwrap(mentions.first)
        XCTAssertEqual(mention.begin, 6, "2 + 2 scalars, a space, the @")
        XCTAssertEqual(mention.end, 10)
        XCTAssertEqual(body.utf16.count, 14, "UTF-16 would have said 9..13")
    }

    func testOffsetsCountCyrillicAndCombiningMarksPerScalar() throws {
        let body = "Привет, é @Борис!" // "é" is e + U+0301: two scalars, one character
        let mentions = RoomMentions.mentions(in: body, room: room, nicks: ["Борис"])
        let mention = try XCTUnwrap(mentions.first)
        XCTAssertEqual(mention.begin, 11)
        XCTAssertEqual(mention.end, 16)
    }

    func testXMLSafeDropsWhatTheBackendDrops() throws {
        XCTAssertEqual(RoomMentions.xmlSafe("a\u{1}b\tc\nd\re\u{FFFE}f\u{FFFF}g\u{1F}"), "ab\tc\nd\ref g".replacingOccurrences(of: " ", with: ""))
        XCTAssertEqual(RoomMentions.xmlSafe("👍🏽 Привет"), "👍🏽 Привет")
        // A control character before a mention: offsets counted on the cleaned body still fit it.
        let body = RoomMentions.xmlSafe("\u{7}\u{7}hi @Anna")
        let mention = try XCTUnwrap(RoomMentions.mentions(in: body, room: room, nicks: ["Anna"]).first)
        XCTAssertEqual(mention.begin, 4)
        XCTAssertEqual(mention.end, 8)
        XCTAssertEqual(body.unicodeScalars.count, 8)
    }

    // MARK: Which @nick counts

    func testLongestNickWinsAndTheURINamesTheRealNick() throws {
        let mentions = RoomMentions.mentions(in: "hi @anna smith and @Anna", room: room, nicks: ["Anna", "Anna Smith"])
        XCTAssertEqual(mentions.count, 2)
        XCTAssertEqual(mentions[0].uri, "xmpp:room@conf.example/Anna%20Smith", "case from the nick, not the text")
        XCTAssertEqual(mentions[0].end - mentions[0].begin, 10)
        XCTAssertEqual(mentions[1].uri, "xmpp:room@conf.example/Anna")
    }

    func testAMentionMustStartAndEndAWord() {
        XCTAssertTrue(RoomMentions.mentions(in: "mail ann@anna.example", room: room, nicks: ["anna"]).isEmpty, "inside a word")
        XCTAssertTrue(RoomMentions.mentions(in: "@Annabel", room: room, nicks: ["Anna"]).isEmpty, "a longer word")
        XCTAssertTrue(RoomMentions.mentions(in: "@Anna_x", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertEqual(RoomMentions.mentions(in: "(@Anna), @Anna! @Anna", room: room, nicks: ["Anna"]).count, 3)
        XCTAssertEqual(RoomMentions.mentions(in: "«@Anna»", room: room, nicks: ["Anna"]).count, 1)
    }

    func testNoNicksOrNoAtMeansNoMentions() {
        XCTAssertTrue(RoomMentions.mentions(in: "@Anna", room: room, nicks: []).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "@Anna", room: room, nicks: [""]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "Anna", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "@", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "end @", room: room, nicks: ["Anna"]).isEmpty)
    }

    func testRepeatedAtSignsAndDuplicateNicks() {
        let mentions = RoomMentions.mentions(in: "@@Anna @Anna", room: room, nicks: ["Anna", "Anna"])
        XCTAssertEqual(mentions.count, 1, "the second @ of @@ is inside a word")
        XCTAssertEqual(mentions.first?.begin, 8)
    }

    func testURIEncodingKeepsTheNickInOneSegment() {
        for nick in ["Anna", "Anna Smith", "a/b", "x?y#z", "Борис", "50%", "a&b=c"] {
            let uri = RoomMentions.uri(room: "Room@Conf.Example?join", nick: nick)
            XCTAssertTrue(uri.hasPrefix("xmpp:room@conf.example/"), uri)
            XCTAssertFalse(uri.dropFirst("xmpp:room@conf.example/".count).contains(where: { " ?#/&=".contains($0) }), uri)
        }
    }

    // MARK: Showing

    func testMentionsMeIsLibtackysWord() {
        // The body names "bob", but only libtacky's mentions_me decides (noping, roles).
        XCTAssertFalse(message(body: "ping bob").mentionsMe)
        XCTAssertTrue(TackyMessage(["timestamp": 1, "content": ["type": "text", "body": "x"], "mentions_me": .bool(true)]).mentionsMe)
    }

    func testARoomRowsNickIsFromJIDsResource() {
        // libtacky's rows carry no `nick` (BUG_89_group_message_menu_no_author_actions).
        let row = TackyMessage(["timestamp": 1, "chat_jid": "room@conf.example?join", "from_jid": "room@conf.example/Amanda"])
        XCTAssertEqual(row.nick, "Amanda")
        let given = TackyMessage(["timestamp": 1, "chat_jid": "room@conf.example?join", "from_jid": "room@conf.example/a", "nick": "b"])
        XCTAssertEqual(given.nick, "b")
        // A 1:1 or a room's private chat has no nick from the resource.
        XCTAssertEqual(TackyMessage(["timestamp": 1, "chat_jid": "anna@example.com", "from_jid": "anna@example.com/phone"]).nick, "")
        XCTAssertEqual(TackyMessage(["timestamp": 1, "chat_jid": "room@conf.example/Amanda", "from_jid": "room@conf.example/Amanda"]).nick, "")
    }

    func testContainsWordFindsALaterWholeWordAfterAPartialOne() {
        XCTAssertTrue(RoomMentions.containsWord("ann", in: "anna and ann"))
        XCTAssertFalse(RoomMentions.containsWord("ann", in: "anna joanne"))
    }

    private func message(body: String, mentions: [JSONValue] = [], outgoing: Bool = false) -> TackyMessage {
        TackyMessage([
            "timestamp": 1, "is_outgoing": .bool(outgoing), "from_jid": "room@conf.example/x", "nick": "x",
            "content": ["type": "text", "body": .string(body)],
            "mentions": .array(mentions)
        ])
    }
}
