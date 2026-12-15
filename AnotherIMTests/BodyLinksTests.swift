import SwiftUI
import XCTest
@testable import AnotherIM

/// The addresses and mentions a bubble's words lead to (`BodyLinks`,
/// anotherim-js test/linkify.test.ts).
final class BodyLinksTests: XCTestCase {
    private let ink = StyledInk(marker: .red, mention: .blue)

    private func found(_ text: String) -> [String] {
        BodyLinks.addresses(in: text).map { String(text[$0.range]) }
    }

    func testAddressesWithASchemeAndPlainSitesAreFound() {
        XCTAssertEqual(found("see https://another.im/privacy, then www.example.org"), ["https://another.im/privacy", "www.example.org"])
        XCTAssertEqual(found("web.telegram.org and t.me/durov"), ["web.telegram.org", "t.me/durov"])
        XCTAssertEqual(found("join xmpp:room@conference.another.im?join"), ["xmpp:room@conference.another.im?join"])
        XCTAssertEqual(found("mailto:abuse@another.im"), ["mailto:abuse@another.im"])
    }

    func testWordsThatOnlyLookLikeAnAddressStayWords() {
        XCTAssertEqual(found("main.rs and README.md, user.id what.is"), [])
        XCTAssertEqual(found("write to tlasol@another.im"), [])
        XCTAssertEqual(found("ftp://x.org/a javascript:alert(1)"), [])
        XCTAssertEqual(found("пример.рф"), [])
    }

    func testPunctuationAndAnUnopenedBracketGoBackToTheSentence() {
        XCTAssertEqual(found("(see https://en.wikipedia.org/wiki/Tcl_(language))."), ["https://en.wikipedia.org/wiki/Tcl_(language)"])
        XCTAssertEqual(found("is it https://another.im?"), ["https://another.im"])
    }

    func testAMentionCarriesItsURIAndTheWholeRoomNone() {
        let person = TackyTypes.Mention(fromWire: ["begin": 0, "end": 4, "uri": "xmpp:r@x/Ann Lee"])
        XCTAssertEqual(BodyLinks.mentionURL(person).flatMap(BodyLinks.mentionURI), "xmpp:r@x/Ann Lee")
        XCTAssertNil(BodyLinks.mentionURL(TackyTypes.Mention(fromWire: ["begin": 0, "end": 4, "uri": "xmpp:r@x", "kind": "everyone"])))
        XCTAssertNil(BodyLinks.mentionURL(TackyTypes.Mention(fromWire: ["begin": 0, "end": 4, "uri": ""])))
    }

    func testAPlainBodyLinksItsAddressesAndAMentionWins() {
        let body = "@Ann https://another.im"
        let mention = TackyTypes.Mention(fromWire: ["begin": 1, "end": 4, "uri": "xmpp:r@x/Ann"])
        let text = BodyLinks.plain(body, mentions: [mention], ink: ink)
        let links = text.runs.compactMap { run in run.link.map { (String(text[run.range].characters), $0) } }
        XCTAssertEqual(links.map(\.0), ["Ann", "https://another.im"])
        XCTAssertEqual(links.first.flatMap { BodyLinks.mentionURI(of: $0.1) }, "xmpp:r@x/Ann")
    }

    func testAStyledLineLinksAnAddressButNotInCode() {
        let runs = [TackyTypes.StyledRun](fromWire: [
            ["text": "go https://another.im ", "styles": [], "marker": false],
            ["text": "https://x.org", "styles": ["mono"], "marker": false]
        ])
        let text = MessageStyling.line(runs, mentions: [], ink: ink)
        let linked = text.runs.filter { $0.link != nil }.map { String(text[$0.range].characters) }
        XCTAssertEqual(linked, ["https://another.im"])
    }

    func testThousandsOfMentionsOverAPlainBodyStayCheapAndTheFirstWins() {
        let body = String(repeating: "a", count: 20_000)
        let mentions = (0 ..< 5000).map { TackyTypes.Mention(begin: 0, end: 20_000, uri: "xmpp:r@x/n\($0)") }
        var text = AttributedString()
        XCTAssertLessThan(seconds { text = BodyLinks.plain(body, mentions: mentions, ink: ink) }, 1)
        XCTAssertEqual(text.runs.count, 1)
        XCTAssertEqual(text.runs.first?.link.flatMap(BodyLinks.mentionURI), "xmpp:r@x/n0")
    }

    func testAPlainBodyMarksOnlyItsFirstMentions() {
        let body = String(repeating: "a ", count: BodyLinks.maxMentions + 10)
        let mentions = (0 ..< BodyLinks.maxMentions + 10).map { TackyTypes.Mention(begin: $0 * 2, end: $0 * 2 + 1, uri: "xmpp:r@x/a") }
        let text = BodyLinks.plain(body, mentions: mentions, ink: ink)
        XCTAssertEqual(text.runs.filter { $0.link != nil }.count, BodyLinks.maxMentions)
    }

    func testManyClosingBracketsAfterAnAddressStayCheap() {
        let body = "https://example.com/a" + String(repeating: ")", count: 5000)
        var addresses: [String] = []
        XCTAssertLessThan(seconds { addresses = found(body) }, 1)
        XCTAssertEqual(addresses, ["https://example.com/a"])
    }

    private func seconds(_ work: () -> Void) -> Double {
        let elapsed = ContinuousClock().measure(work)
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    func testANickWrittenWithoutAMentionIsFoundForTheRoom() {
        let found = RoomMentions.mentions(in: "hi @tlasol and @nobody", room: "r@x", nicks: ["tlasol", "Ann"])
        XCTAssertEqual(found.map(\.uri), ["xmpp:r@x/tlasol"])
    }

    // MARK: Spans

    private func span(_ kind: String, _ begin: Int, _ end: Int, href: String? = nil) -> TackyTypes.Span {
        var wire: [String: JSONValue] = ["kind": .string(kind), "begin": .number(Double(begin)), "end": .number(Double(end))]
        if let href { wire["href"] = .string(href) }
        return TackyTypes.Span(fromWire: .object(wire))
    }

    func testSpansAreReadInCodePointsAndBadOnesLeftOut() {
        let body = "Read 👨‍👩‍👧 the docs now, the butler did it"
        let scalars = Array(body.unicodeScalars)
        let docs = scalars.count - 31
        let found = BodyLinks.spans(
            [
                span("spoiler", scalars.count - 17, scalars.count),
                span("link", docs, docs + 8, href: "https://ex.org/d"),
                span("link", 0, 4, href: "javascript:alert(1)"),
                span("link", docs + 4, docs + 12, href: "https://over.lap"),
                span("spoiler", 5, 6),
                span("glow", 0, 4),
                span("spoiler", 4, 400)
            ],
            in: body
        )
        XCTAssertEqual(found.map { String(body[$0.range]) }, ["the docs", "the butler did it"])
        XCTAssertEqual(found.map(\.mark), [.link(URL(string: "https://ex.org/d")!), .spoiler])
    }

    func testAPlainBodyHidesASpoilerAndAHiddenLinkCarriesItsAddress() throws {
        let body = "see example.org docs, ending: https://spoil.er"
        let text = BodyLinks.plain(body, mentions: [], spans: [span("link", 4, 20, href: "xmpp:a@b?join"), span("spoiler", 30, 46)], ink: ink)
        let links = text.runs.compactMap { run in run.link.map { (String(text[run.range].characters), $0, run.foregroundColor) } }
        XCTAssertEqual(links.map(\.0), ["example.org docs", "https://spoil.er"])
        XCTAssertEqual(BodyLinks.hiddenAddress(of: links[0].1)?.absoluteString, "xmpp:a@b?join")
        XCTAssertEqual(links[1].1, BodyLinks.veilURL)
        XCTAssertEqual(links[1].2, .clear)
        XCTAssertTrue(BodyLinks.isVeiled(text))
        XCTAssertEqual(BodyLinks.spoken(text), "see example.org docs, ending: Spoiler")

        let shown = BodyLinks.unveiled(text)
        XCTAssertFalse(BodyLinks.isVeiled(shown))
        XCTAssertEqual(String(shown.characters), body)
        XCTAssertNil(shown.runs.first { String(shown[$0.range].characters) == "https://spoil.er" }?.foregroundColor)
    }

    func testAOneLinePreviewLeavesASpoilersWordsOut() {
        XCTAssertEqual(BodyLinks.veiled("the butler did it", spans: [span("spoiler", 4, 14)]), "the ▒▒▒▒▒▒ ▒▒▒ it")
        XCTAssertEqual(BodyLinks.veiled("docs here", spans: [span("link", 0, 4, href: "https://ex.org")]), "docs here")
    }

    func testCopyLinkTakesAHiddenLinksAddress() {
        let hidden = [span("link", 0, 4, href: "https://ex.org/d")]
        XCTAssertEqual(ChatMessageCopy.firstLink(in: "docs and https://another.im", spans: hidden), "https://ex.org/d")
        XCTAssertEqual(ChatMessageCopy.firstLink(in: "see https://another.im docs", spans: [span("link", 23, 27, href: "https://ex.org/d")]), "https://another.im")
        XCTAssertEqual(ChatMessageCopy.firstLink(in: "the butler", spans: [span("spoiler", 0, 3)]), nil)
    }
}
