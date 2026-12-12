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
}
