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
        XCTAssertEqual(mentions[0].uri, "xmpp:room@conf.example/Anna Smith", "case from the nick, not the text")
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

    /// libtacky takes the uri with the nick as it is and encodes it for the wire itself (message.tcl MentionUriWire)
    func testAURIKeepsTheNickAsItIs() {
        for nick in ["Anna", "Anna Smith", "a/b", "No #1", "Борис", "50%", "a&b=c", "%20"] {
            let uri = RoomMentions.uri(room: "Room@Conf.Example?join", nick: nick)
            XCTAssertEqual(uri, "xmpp:room@conf.example/" + nick)
            XCTAssertEqual(RoomMentions.nick(fromURI: uri, room: room), nick, uri)
        }
        XCTAssertNil(RoomMentions.nick(fromURI: "xmpp:other@conf.example/Anna", room: room), "another room")
        XCTAssertNil(RoomMentions.nick(fromURI: "https://room@conf.example/Anna", room: room))
        XCTAssertNil(RoomMentions.nick(fromURI: "xmpp:room@conf.example", room: room))
    }

    /// anotherim-js state/mentions.ts `typedAt`: case and all first, else the one nick written in another case
    func testOfNicksThatDifferOnlyInCaseTheOneWrittenIsNamed() {
        let both = ["Ann", "ann"]
        XCTAssertEqual(RoomMentions.mentions(in: "@ann", room: room, nicks: both).first?.uri, "xmpp:room@conf.example/ann")
        XCTAssertEqual(RoomMentions.mentions(in: "@Ann", room: room, nicks: both).first?.uri, "xmpp:room@conf.example/Ann")
        XCTAssertTrue(RoomMentions.mentions(in: "@ANN", room: room, nicks: both).isEmpty, "two could be meant: nobody is named")
        XCTAssertEqual(RoomMentions.mentions(in: "@ANN", room: room, nicks: ["Ann"]).first?.uri, "xmpp:room@conf.example/Ann")
    }

    func testANickInCodeOrInAnAddressNamesNobody() {
        XCTAssertTrue(RoomMentions.mentions(in: "run `git log @Anna` now", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "```\nmail @Anna\n```", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "```\nnever closed @Anna", room: room, nicks: ["Anna"]).isEmpty)
        XCTAssertTrue(RoomMentions.mentions(in: "see https://example.org/ @Anna/x", room: room, nicks: ["Anna"]).count <= 1)
        let mixed = RoomMentions.mentions(in: "`@Anna` and @Anna", room: room, nicks: ["Anna"])
        XCTAssertEqual(mixed.count, 1)
        XCTAssertEqual(mixed.first?.begin, 13)
        XCTAssertEqual(RoomMentions.mentions(in: "a ` lone tick @Anna", room: room, nicks: ["Anna"]).count, 1, "no span without its end")
    }

    func testAMemberWhoIsOutIsNamedByTheirAddress() throws {
        let mention = try XCTUnwrap(RoomMentions.mentions(in: "@Bob hi", room: room, nicks: ["Bob"], absent: ["Bob": "bob@example.org"]).first)
        XCTAssertEqual(mention.uri, "xmpp:bob@example.org")
        XCTAssertEqual(mention.jid, "bob@example.org")
        XCTAssertEqual(RoomMentions.mentions(in: "@Bob hi", room: room, nicks: ["Bob"], absent: ["Bob": ""]).first?.uri, "xmpp:room@conf.example/Bob")
    }

    func testABodyOfBareAtsStaysCheap() {
        let body = String(repeating: "@ ", count: 50_000)
        var found: [TackyTypes.Mention] = []
        XCTAssertLessThan(seconds { found = RoomMentions.mentions(in: body, room: room, nicks: ["Anna", "Anna Smith"]) }, 1)
        XCTAssertEqual(found, [])
    }

    func testOnlyTheFirstAtsOfABodyAreLookedAtWithTheirOffsetsRight() throws {
        let body = "👍🏽 " + String(repeating: "@Anna ", count: RoomMentions.maxAts + 10)
        let found = RoomMentions.mentions(in: body, room: room, nicks: ["Anna"])
        XCTAssertEqual(found.count, RoomMentions.maxAts)
        let last = try XCTUnwrap(found.last)
        XCTAssertEqual(last.begin, 3 + (RoomMentions.maxAts - 1) * 6 + 1)
        XCTAssertEqual(RoomMentions.range(begin: last.begin, end: last.end, in: body).map { String(body[$0]) }, "Anna")
    }

    func testManyCodeSpansBeforeAtsStayCheapAndStayClosed() {
        let body = String(repeating: "` @Anna` x ", count: 10_000) + "@Anna"
        var found: [TackyTypes.Mention] = []
        XCTAssertLessThan(seconds { found = RoomMentions.mentions(in: body, room: room, nicks: ["Anna"]) }, 1)
        XCTAssertEqual(found.map(\.begin), [body.unicodeScalars.count - 4])
    }

    private func seconds(_ work: () -> Void) -> Double {
        let elapsed = ContinuousClock().measure(work)
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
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

    func testTheNicksAreAskedForOnlyForADeletionAfterAnAt() {
        var asked = 0
        func nicks() -> [String] {
            asked += 1
            return ["Anna"]
        }
        var text = ""
        for character in "hello @Anna, see you" {
            let next = text + String(character)
            XCTAssertNil(RoomMentions.collapsePartialMention(old: text, new: next, nicks: nicks()))
            text = next
        }
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "hello there", new: "hello ther", nicks: nicks()))
        XCTAssertNil(RoomMentions.collapsePartialMention(old: "x @Anna", new: "x Anna", nicks: nicks()), "the @ itself")
        XCTAssertEqual(asked, 0, "typing and deleting with no @ before it build no candidates")
        XCTAssertEqual(RoomMentions.collapsePartialMention(old: "x @Anna y", new: "x @Ana y", nicks: nicks()), "x y")
        XCTAssertEqual(asked, 1)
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
