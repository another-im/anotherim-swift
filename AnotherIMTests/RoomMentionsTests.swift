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
        let range = try XCTUnwrap(RoomMentions.range(begin: mention.begin, end: mention.end, in: body))
        XCTAssertEqual(String(body[range]), "Anna")
    }

    func testOffsetsCountCyrillicAndCombiningMarksPerScalar() throws {
        let body = "Привет, é @Борис!" // "é" is e + U+0301: two scalars, one character
        let mentions = RoomMentions.mentions(in: body, room: room, nicks: ["Борис"])
        let mention = try XCTUnwrap(mentions.first)
        XCTAssertEqual(mention.begin, 11)
        XCTAssertEqual(mention.end, 16)
        XCTAssertEqual(RoomMentions.range(begin: mention.begin, end: mention.end, in: body).map { String(body[$0]) }, "Борис")
    }

    func testRangeRefusesOffsetsThatDoNotFit() {
        let body = "e\u{301}x" // é as two scalars
        XCTAssertNil(RoomMentions.range(begin: -1, end: 1, in: body))
        XCTAssertNil(RoomMentions.range(begin: 2, end: 2, in: body), "empty")
        XCTAssertNil(RoomMentions.range(begin: 2, end: 1, in: body), "reversed")
        XCTAssertNil(RoomMentions.range(begin: 0, end: 4, in: body), "past the end")
        XCTAssertNil(RoomMentions.range(begin: 1, end: 3, in: body), "splits é")
        XCTAssertEqual(RoomMentions.range(begin: 0, end: 2, in: body).map { String(body[$0]) }, "e\u{301}")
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

    func testURIEncodingRoundTrips() {
        for nick in ["Anna", "Anna Smith", "a/b", "x?y#z", "Борис", "50%", "a&b=c"] {
            let uri = RoomMentions.uri(room: "Room@Conf.Example?join", nick: nick)
            XCTAssertTrue(uri.hasPrefix("xmpp:room@conf.example/"), uri)
            XCTAssertFalse(uri.dropFirst("xmpp:room@conf.example/".count).contains(where: { " ?#/&=".contains($0) }), uri)
            XCTAssertEqual(RoomMentions.nick(fromURI: uri, room: room), nick, uri)
        }
        XCTAssertNil(RoomMentions.nick(fromURI: "xmpp:other@conf.example/Anna", room: room), "another room")
        XCTAssertNil(RoomMentions.nick(fromURI: "https://room@conf.example/Anna", room: room))
        XCTAssertNil(RoomMentions.nick(fromURI: "xmpp:room@conf.example", room: room))
    }

    // MARK: The composer

    func testActiveQueryIsTheLastAtOfTheLine() {
        XCTAssertEqual(RoomMentions.activeQuery(in: "hello @an")?.text, "an")
        XCTAssertEqual(RoomMentions.activeQuery(in: "@")?.text, "")
        XCTAssertEqual(RoomMentions.activeQuery(in: "hi @Anna S")?.text, "Anna S", "a nick may have a space")
        XCTAssertNil(RoomMentions.activeQuery(in: "mail me@home"), "not at a word start")
        XCTAssertNil(RoomMentions.activeQuery(in: "@an\nnext"), "the line ended")
        XCTAssertNil(RoomMentions.activeQuery(in: "@Anna  x"), "two spaces end it")
        XCTAssertNil(RoomMentions.activeQuery(in: "@Anna Smith "), "a finished second word")
        XCTAssertNil(RoomMentions.activeQuery(in: "@" + String(repeating: "a", count: 65)))
        XCTAssertNil(RoomMentions.activeQuery(in: "no at"))
    }

    func testSuggestionsOrderAndFilter() {
        let candidates = [
            MentionCandidate(nick: "anton", jid: "", rank: .participant, isPresent: false),
            MentionCandidate(nick: "Anna", jid: "", rank: .participant, isPresent: true),
            MentionCandidate(nick: "Andrés", jid: "", rank: .owner, isPresent: true),
            MentionCandidate(nick: "Joanna", jid: "", rank: .admin, isPresent: true),
            MentionCandidate(nick: "me", jid: "", rank: .owner, isPresent: true),
            MentionCandidate(nick: "Anna", jid: "", rank: .visitor, isPresent: true)
        ]
        let anNames = RoomMentions.suggestions(for: "an", candidates: candidates, excluding: "me").map(\.nick)
        XCTAssertEqual(anNames, ["Andrés", "Anna", "anton", "Joanna"], "prefix (present, rank, name) before contains; duplicates once")
        XCTAssertEqual(RoomMentions.suggestions(for: "andres", candidates: candidates, excluding: "me").map(\.nick), ["Andrés"], "diacritics")
        XCTAssertFalse(RoomMentions.suggestions(for: "", candidates: candidates, excluding: "me").contains { $0.nick == "me" })
        XCTAssertEqual(RoomMentions.suggestions(for: "", candidates: candidates, excluding: "me", limit: 2).count, 2)
        XCTAssertTrue(RoomMentions.suggestions(for: "zz", candidates: candidates, excluding: "me").isEmpty)
    }

    func testCompleteReplacesTheQuery() throws {
        let text = "hey @an"
        let query = try XCTUnwrap(RoomMentions.activeQuery(in: text))
        XCTAssertEqual(RoomMentions.complete(text, query: query, nick: "Anna Smith"), "hey @Anna Smith ")
        let bogus = RoomMentions.Query(at: "x".endIndex, text: "")
        XCTAssertEqual(RoomMentions.complete("", query: bogus, nick: "A"), "", "a query from another text changes nothing")
    }

    func testBackspaceIntoAMentionTakesTheWholeToken() {
        XCTAssertEqual(RoomMentions.collapsePartialMention(old: "hi @Anna Smith ok", new: "hi @Anna Smth ok", nicks: ["Anna Smith"]), "hi ok")
        XCTAssertEqual(RoomMentions.collapsePartialMention(old: "@Anna", new: "@Ann", nicks: ["Anna"]), "")
        XCTAssertEqual(RoomMentions.collapsePartialMention(old: "x @Anna y", new: "x @nna y", nicks: ["Anna"]), "x y")
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "x @Anna", new: "x Anna", nicks: ["Anna"]), "the @ alone is an ordinary deletion")
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "x @Anna y", new: "x @Anna ", nicks: ["Anna"]), "outside the token")
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "@Anna", new: "@Annax", nicks: ["Anna"]), "typing, not deleting")
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "@Anna", new: "@An", nicks: ["Anna"]), "two at once: a selection")
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "@Annabel", new: "@Annabe", nicks: ["Anna"]), "not a token")
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "mail@Anna", new: "mail@Ann", nicks: ["Anna"]))
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "", new: "", nicks: ["Anna"]))
    }

    // MARK: Showing

    func testHighlightRangesSkipWhatDoesNotFitAndSort() {
        let body = "@Ben and @Anna"
        let mentions = [
            TackyTypes.Mention(begin: 10, end: 14, uri: "xmpp:room@conf.example/Anna"),
            TackyTypes.Mention(begin: 1, end: 4, uri: "xmpp:room@conf.example/Ben"),
            TackyTypes.Mention(begin: 12, end: 40, uri: "xmpp:room@conf.example/X")
        ]
        let ranges = RoomMentions.highlightRanges(in: body, mentions: mentions)
        XCTAssertEqual(ranges.map { String(body[$0]) }, ["Ben", "Anna"])
    }

    func testMentionsMe() {
        let byReference = message(body: "hey there", mentions: [["begin": 0, "end": 3, "uri": "xmpp:room@conf.example/me%20too"]])
        XCTAssertTrue(RoomMentions.mentionsMe(byReference, room: room, myNick: "me too", myJID: "me@example.org"))
        let byJID = message(body: "x", mentions: [["begin": 0, "end": 1, "uri": "xmpp:me@example.org"]])
        XCTAssertTrue(RoomMentions.mentionsMe(byJID, room: room, myNick: "zz", myJID: "Me@Example.org"))
        XCTAssertTrue(RoomMentions.mentionsMe(message(body: "ping Bob, are you there"), room: room, myNick: "bob", myJID: ""))
        XCTAssertFalse(RoomMentions.mentionsMe(message(body: "bobby"), room: room, myNick: "bob", myJID: ""), "a longer word")
        XCTAssertFalse(RoomMentions.mentionsMe(message(body: "a b"), room: room, myNick: "a", myJID: ""), "one letter is too noisy")
        XCTAssertFalse(RoomMentions.mentionsMe(message(body: "bob", outgoing: true), room: room, myNick: "bob", myJID: ""), "our own")
        let other = message(body: "x", mentions: [["begin": 0, "end": 1, "uri": "xmpp:other@conf.example/bob"]])
        XCTAssertFalse(RoomMentions.mentionsMe(other, room: room, myNick: "bob", myJID: ""), "another room's bob")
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
