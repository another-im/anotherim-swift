import SwiftUI
import XCTest
@testable import AnotherIM

/// The drawing of libtacky's XEP-0393 tree (`MessageStyling`), the row that
/// chooses between it and the plain body, and the one-line preview without
/// fences and a leading quote (anotherim-js test/styled.test.ts,
/// test/reply-quote.test.ts, test/mentions.test.ts). The trees are what
/// `styling.tcl` emits for the same text; its own suite proves the parser,
/// so nothing here parses.
final class MessageStylingTests: XCTestCase {
    private let ink = StyledInk(marker: .red, mention: .blue)

    // MARK: Fixtures
    private func run(_ text: String, _ styles: [String] = [], marker: Bool = false) -> JSONValue {
        ["text": .string(text), "styles": .array(styles.map { .string($0) }), "marker": .bool(marker)]
    }

    /// The three runs of one span: marker, text, marker.
    private func span(_ character: String, _ style: String, _ text: String, over: [String] = []) -> [JSONValue] {
        let styles = over + [style]
        return [run(character, styles, marker: true), run(text, styles), run(character, styles, marker: true)]
    }

    private func line(_ runs: [JSONValue]) -> JSONValue {
        ["kind": "plain", "runs": .array(runs)]
    }

    private func blocks(_ list: [JSONValue]) -> [TackyTypes.StyledBlock] {
        [TackyTypes.StyledBlock](fromWire: .array(list))
    }

    private func row(_ body: String, styled: [JSONValue]? = nil, extra: [String: JSONValue] = [:]) -> TackyMessage {
        var fields: [String: JSONValue] = ["timestamp": 1, "content": ["type": "text", "body": .string(body)]]
        if let styled { fields["styled"] = .array(styled) }
        fields.merge(extra) { _, new in new }
        return TackyMessage(.object(fields))
    }

    /// One run of a text: the words, the intents over them, whether dimmed as a directive, whether a mention.
    private struct Span {
        let text: String
        let intent: InlinePresentationIntent
        let isMarker: Bool
        let isMention: Bool
    }

    private func spans(_ text: AttributedString) -> [Span] {
        text.runs.map { piece in
            Span(
                text: String(text[piece.range].characters),
                intent: piece.inlinePresentationIntent ?? [],
                isMarker: piece.foregroundColor == ink.marker,
                isMention: piece.foregroundColor == ink.mention
            )
        }
    }

    private func onlyText(_ pieces: [StyledPiece], file: StaticString = #filePath, line: UInt = #line) -> AttributedString {
        guard pieces.count == 1, case .text(let text) = pieces[0] else {
            XCTFail("not one text: \(pieces)", file: file, line: line)
            return AttributedString()
        }
        return text
    }

    // MARK: styledRun
    func testPlainTextIsBareAndEachStyleIsItsIntent() {
        let plain = onlyText(MessageStyling.pieces(blocks([line([run("just text")])]), ink: ink))
        XCTAssertEqual(String(plain.characters), "just text")
        XCTAssertNil(plain.runs.first?.inlinePresentationIntent)
        for (style, intent) in [("bold", InlinePresentationIntent.stronglyEmphasized), ("italic", .emphasized), ("strike", .strikethrough), ("mono", .code)] {
            let text = onlyText(MessageStyling.pieces(blocks([line([run("x", [style])])]), ink: ink))
            XCTAssertEqual(text.runs.first?.inlinePresentationIntent, intent, style)
        }
    }

    @MainActor func testAStyledRunGetsAFaceWhereItIsDrawnAndPlainWordsKeepTheBubbles() {
        let text = onlyText(MessageStyling.pieces(blocks([line([run("plain "), run("it", ["italic"]), run("code", ["mono"])])]), ink: ink))
        let faced = MessageStyling.faced(text)
        XCTAssertEqual(faced.runs.map { $0.font == nil }, [true, false, false])
        XCTAssertEqual(String(faced.characters), "plain itcode")
    }

    func testNestedSpansAccumulate() {
        let text = onlyText(MessageStyling.pieces(blocks([line([run("both", ["bold", "italic"])])]), ink: ink))
        XCTAssertEqual(text.runs.first?.inlinePresentationIntent, [.stronglyEmphasized, .emphasized])
        XCTAssertEqual(String(text.characters), "both")
    }

    func testADirectiveStaysVisibleDimmedWithItsSpan() {
        let text = onlyText(MessageStyling.pieces(blocks([line([run("*", ["bold"], marker: true)])]), ink: ink))
        XCTAssertEqual(String(text.characters), "*")
        XCTAssertEqual(text.runs.first?.inlinePresentationIntent, .stronglyEmphasized)
        XCTAssertEqual(text.runs.first?.foregroundColor, ink.marker)
    }

    func testAStyleNotKnownIsIgnoredTheTextKept() {
        let text = onlyText(MessageStyling.pieces(blocks([line([run("x", ["sparkle"])])]), ink: ink))
        XCTAssertEqual(String(text.characters), "x")
        XCTAssertNil(text.runs.first?.inlinePresentationIntent)
    }

    // MARK: styled
    func testOneLinePerPlainBlockAndAnEmptyBlockAnEmptyLine() {
        let text = onlyText(MessageStyling.pieces(blocks([line([run("one")]), ["kind": "plain", "runs": []], line([run("three")])]), ink: ink))
        XCTAssertEqual(String(text.characters).components(separatedBy: "\n"), ["one", "", "three"])
    }

    func testTheXEPsMonospaceInsideStrong() {
        let runs = [run("This is "), run("*", ["bold"], marker: true)] + span("`", "mono", "monospace and bold", over: ["bold"]) + [run("*", ["bold"], marker: true)]
        let text = onlyText(MessageStyling.pieces(blocks([line(runs)]), ink: ink))
        let drawn = spans(text).dropFirst().map { "\($0.text)|\($0.intent.rawValue)|\($0.isMarker)" }
        let bold = InlinePresentationIntent.stronglyEmphasized.rawValue
        let boldMono = InlinePresentationIntent([.stronglyEmphasized, .code]).rawValue
        XCTAssertEqual(drawn, ["*|\(bold)|true", "`|\(boldMono)|true", "monospace and bold|\(boldMono)|false", "`|\(boldMono)|true", "*|\(bold)|true"])
        XCTAssertEqual(String(text.characters), "This is *`monospace and bold`*")
    }

    func testAPreformattedBlockIsAFrameWithItsLanguageAndNoFences() {
        let pieces = MessageStyling.pieces(blocks([["kind": "pre", "text": "(println \"Hello, world!\")", "lang": "clojure", "fence": true]]), ink: ink)
        XCTAssertEqual(pieces, [.pre(lang: "clojure", text: "(println \"Hello, world!\")")])
        let bare = MessageStyling.pieces(blocks([["kind": "pre", "text": "x", "lang": "", "fence": true]]), ink: ink)
        XCTAssertEqual(bare, [.pre(lang: "", text: "x")])
    }

    func testAQuotationNestsAndSaysNoMarker() {
        let tree = blocks([
            ["kind": "quote", "depth": 1, "blocks": [
                ["kind": "quote", "depth": 2, "blocks": [line([run("That that is, is.")])]],
                line([run("Said the old hermit of Prague.")])
            ]],
            line([run("Who?")])
        ])
        let pieces = MessageStyling.pieces(tree, ink: ink)
        guard pieces.count == 2, case let .quote(depth, inner) = pieces[0], case .text(let who) = pieces[1] else {
            return XCTFail("\(pieces)")
        }
        XCTAssertEqual(depth, 1)
        XCTAssertEqual(String(who.characters), "Who?")
        guard inner.count == 2, case let .quote(innerDepth, innermost) = inner[0], case .text(let said) = inner[1] else {
            return XCTFail("\(inner)")
        }
        XCTAssertEqual(innerDepth, 2)
        XCTAssertEqual(innermost, [.text(AttributedString("That that is, is."))])
        XCTAssertEqual(String(said.characters), "Said the old hermit of Prague.")
    }

    func testItParsesNothingItself() {
        let text = onlyText(MessageStyling.pieces(blocks([line([run("*not bold *")])]), ink: ink))
        XCTAssertEqual(String(text.characters), "*not bold *")
        XCTAssertNil(text.runs.first?.inlinePresentationIntent)
    }

    // MARK: The row
    func testARowWithATreeDrawsItAndOneWithoutDoesNot() throws {
        let strong = row("*strong span*", styled: [line(span("*", "bold", "strong span"))])
        let tree = try XCTUnwrap(MessageStyling.blocks(of: strong))
        let text = onlyText(MessageStyling.pieces(tree, ink: ink))
        XCTAssertEqual(String(text.characters), "*strong span*")
        XCTAssertEqual(spans(text).filter(\.isMarker).map(\.text), ["*", "*"])
        XCTAssertNil(MessageStyling.blocks(of: row("say it loud")))
        XCTAssertNil(MessageStyling.blocks(of: row("*x*", styled: [line(span("*", "bold", "x"))], extra: ["retracted": true])))
    }

    func testThePreferenceIsOnByDefault() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MessageStylingTests"))
        defaults.removePersistentDomain(forName: "MessageStylingTests")
        XCTAssertTrue(MessageStyling.isOn(in: defaults))
        defaults.set(false, forKey: MessageStyling.defaultsKey)
        XCTAssertFalse(MessageStyling.isOn(in: defaults))
        defaults.removePersistentDomain(forName: "MessageStylingTests")
    }

    func testAnActionKeepsItsCommandBeforeTheFirstLine() throws {
        let styled = [line([run("waves at "), run("*", ["bold"], marker: true), run("Ann", ["bold"]), run("*", ["bold"], marker: true)])]
        let message = row("/me waves at *Ann*", styled: styled, extra: ["me": true])
        let pieces = MessageStyling.pieces(try XCTUnwrap(MessageStyling.blocks(of: message)), ink: ink, lead: "/me ")
        XCTAssertEqual(String(onlyText(pieces).characters), "/me waves at *Ann*")
    }

    // MARK: Mentions
    func testAMentionIsFoundAgainByItsWordsNotInALongerWordOrCode() {
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array("*hi* @Ann and @Annie"), words: ["@Ann"]), [5 ..< 9])
        let text = onlyText(MessageStyling.pieces(blocks([line([run("hey "), run("@Ann", ["bold"])])]), mentions: [StyledMention(words: "@Ann")], ink: ink))
        let mention = spans(text).filter(\.isMention)
        XCTAssertEqual(mention.map(\.text), ["@Ann"])
        XCTAssertEqual(mention.first?.intent, .stronglyEmphasized)
        let code = onlyText(MessageStyling.pieces(blocks([line([run("see "), run("@Ann", ["mono"])])]), mentions: [StyledMention(words: "@Ann")], ink: ink))
        XCTAssertTrue(spans(code).allSatisfy { !$0.isMention })
    }

    func testAMentionsWordsAreReadByCodePoints() {
        let mention = TackyTypes.Mention(fromWire: ["begin": 2, "end": 7, "uri": "xmpp:r@x/Mira"])
        let words = MessageStyling.mentionWords("\u{1F642} @Mira and @Ann", mentions: [mention])
        XCTAssertEqual(words.map(\.words), ["@Mira"])
        XCTAssertEqual(words.first?.link.flatMap(BodyLinks.mentionURI), "xmpp:r@x/Mira")
    }

    // MARK: A reply without its quote
    func testAReplyLeavesOutItsQuote() {
        XCTAssertEqual(MessageStyling.withoutQuote("> a\n> b\nwords"), "words")
        XCTAssertEqual(MessageStyling.withoutQuote("> a\n\nwords"), "words")
        XCTAssertEqual(MessageStyling.withoutQuote("words\n> later quote"), "words\n> later quote")
        XCTAssertEqual(MessageStyling.withoutQuote("> only a quote"), "> only a quote")
    }

    func testTheTreesLeadingQuoteBlocksGoTheSameWay() {
        let quote: JSONValue = ["kind": "quote", "depth": 1, "blocks": [line([run("q")])]]
        let empty: JSONValue = ["kind": "plain", "runs": []]
        let words = line([run("words")])
        XCTAssertEqual(MessageStyling.withoutQuoteBlocks(blocks([quote, empty, words])), blocks([words]))
        XCTAssertEqual(MessageStyling.withoutQuoteBlocks(blocks([words, quote])), blocks([words, quote]))
        XCTAssertEqual(MessageStyling.withoutQuoteBlocks(blocks([quote])), blocks([quote]))
    }

    func testMentionsOnALongLineOfTheirWordAreFoundInOneWalk() {
        // A line the sender filled with a one-letter mention's word: every
        // standalone place once, never overlapping, and quickly -- the
        // words and the line are both theirs to make long.
        let line = Array(repeating: "a ", count: 8192).joined()
        let characters = Array(line)
        let ranges = MessageStyling.mentionRanges(in: characters, words: ["a", "a a"])
        XCTAssertEqual(ranges.count, 8192)
        XCTAssertEqual(ranges.first, 0 ..< 1)
        XCTAssertEqual(ranges.last, 16382 ..< 16383)
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array("ab ab"), words: ["b", "ab"]), [0 ..< 2, 3 ..< 5], "a word inside another is not it")
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array("ab ab"), words: ["ab", "b"]), [0 ..< 2, 3 ..< 5])
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array("a a"), words: ["a a", "a"]), [0 ..< 3], "the longer first takes the place")
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array("x"), words: ["", "xy"]), [])
    }

    func testAWordGivenTwiceIsLookedForOnceAndKeepsItsFirstIndex() {
        let places = MessageStyling.mentionPlaces(in: Array("b a b"), words: ["a", "a", "b", "a"])
        XCTAssertEqual(places.map(\.range), [0 ..< 1, 2 ..< 3, 4 ..< 5])
        XCTAssertEqual(places.map(\.word), [2, 0, 2])
    }

    func testTooManyOrTooLongMentionWordsAreLeftOut() {
        let names = (0 ..< MessageStyling.maxMentionWords + 8).map { "w\($0)" }
        let found = MessageStyling.mentionPlaces(in: Array(names.joined(separator: " ")), words: names)
        XCTAssertEqual(Set(found.map(\.word)), Set(0 ..< MessageStyling.maxMentionWords))
        let longest = String(repeating: "n", count: MessageStyling.maxMentionWordLength)
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array(longest + " x"), words: [longest]).count, 1)
        XCTAssertEqual(MessageStyling.mentionRanges(in: Array(longest + "n x"), words: [longest + "n"]), [])
    }

    func testLongOverlappingMentionWordsOnOneRepeatedLetterStayCheap() {
        let characters = Array(String(repeating: "a", count: 20_000))
        let words = (0 ..< 64).map { String(repeating: "a", count: 1000 + $0) }
        var ranges: [Range<Int>] = []
        XCTAssertLessThan(seconds { ranges = MessageStyling.mentionRanges(in: characters, words: words + words) }, 1)
        XCTAssertEqual(ranges, [])
    }

    func testAShortMentionWordFoundThousandsOfTimesInALineStaysCheap() {
        let body = String(repeating: "a ", count: 8000)
        let tree = blocks([line([run(body)])])
        var pieces: [StyledPiece] = []
        XCTAssertLessThan(seconds { pieces = MessageStyling.pieces(tree, mentions: [StyledMention(words: "a")], ink: ink) }, 1)
        XCTAssertEqual(spans(onlyText(pieces)).filter(\.isMention).count, 8000)
    }

    func testThousandsOfAddressesAndMentionsInARunStayCheap() {
        let body = String(repeating: "go example.com ", count: 1000)
        let runs = [TackyTypes.StyledRun](fromWire: [["text": .string(body), "styles": [], "marker": false]])
        var text = AttributedString()
        XCTAssertLessThan(seconds { text = MessageStyling.line(runs, mentions: [StyledMention(words: "go")], ink: ink) }, 1)
        let linked = spans(text).filter(\.isMention)
        XCTAssertEqual(linked.count, 2000)
        XCTAssertEqual(Set(linked.map(\.text)), ["go", "example.com"])
    }

    func testThousandsOfMentionsOverTheWholeBodyStayCheap() {
        let body = String(repeating: "a", count: 20_000)
        let mentions = Array(repeating: TackyTypes.Mention(begin: 0, end: 20_000, uri: "xmpp:r@x/a"), count: 5000)
        var words: [StyledMention] = []
        XCTAssertLessThan(seconds { words = MessageStyling.mentionWords(body, mentions: mentions) }, 1)
        XCTAssertEqual(words, [])
    }

    private func seconds(_ work: () -> Void) -> Double {
        let elapsed = ContinuousClock().measure(work)
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    func testAStyledReplyDrawsNoQuoteAndTheListReadsTheWords() throws {
        let quote: JSONValue = ["kind": "quote", "depth": 1, "blocks": [line([run("если ты не замеитла")])]]
        let reply = row("> если ты не замеитла\nдада", styled: [quote, line([run("дада")])], extra: ["reply_to_ts": 5])
        let tree = try XCTUnwrap(MessageStyling.blocks(of: reply))
        XCTAssertEqual(String(onlyText(MessageStyling.pieces(tree, ink: ink)).characters), "дада")
        XCTAssertEqual(ChatMessagePreview.text(for: reply), "дада")
        // A client's "Quote" (no XEP-0461): the bubble keeps it, the list reads the words.
        let quoted = row("> если ты не замеитла\nдада", styled: [quote, line([run("дада")])])
        XCTAssertEqual(MessageStyling.blocks(of: quoted)?.count, 2)
        XCTAssertEqual(ChatMessagePreview.text(for: quoted), "дада")
        XCTAssertEqual(ChatMessagePreview.text(for: row("> only a quote")), "> only a quote")
    }

    // MARK: A one-line preview without code fences
    func testThePreviewDropsTheFenceLines() {
        XCTAssertEqual(MessageStyling.withoutFences("```\nann@undercity ~> free\n```"), "ann@undercity ~> free\n")
        XCTAssertEqual(MessageStyling.withoutFences("Here is the fix:\n```tcl\nproc x {} {}\n```\nok"), "Here is the fix:\nproc x {} {}\nok")
        XCTAssertEqual(MessageStyling.withoutFences("an unclosed ```\nline"), "an unclosed ```\nline")
        XCTAssertEqual(MessageStyling.withoutFences("```\n```"), "```\n```")
        XCTAssertEqual(MessageStyling.withoutFences("no fences"), "no fences")
    }

    func testTheChatListRowReadsIt() {
        let message = row("```\nann@undercity ~> free -m\ntotal 32\n```", extra: ["is_outgoing": true])
        XCTAssertEqual(ChatMessagePreview.text(for: message), "You: ann@undercity ~> free -m total 32")
        XCTAssertEqual(ChatMessagePreview.parts(for: message).words, "ann@undercity ~> free -m total 32")
        // The inline directives stay, as the bubble keeps them.
        XCTAssertEqual(ChatMessagePreview.text(for: row("*bold* and _it_")), "*bold* and _it_")
    }

    // MARK: Spans

    private func spoiler(_ begin: Int, _ end: Int) -> TackyTypes.Span {
        TackyTypes.Span(fromWire: ["kind": "spoiler", "begin": .number(Double(begin)), "end": .number(Double(end))])
    }

    private func veiledWords(_ pieces: [StyledPiece]) -> [String] {
        pieces.flatMap { piece -> [String] in
            switch piece {
            case .text(let text): text.runs.filter { $0.link == BodyLinks.veilURL }.map { String(text[$0.range].characters) }
            case .pre: []
            case .quote(_, let inner): veiledWords(inner)
            }
        }
    }

    /// a span is laid where it stands, not wherever its words are: across runs and lines, inside a word, once
    func testASpoilerIsLaidOverTheStyledLinesItStandsIn() {
        let body = "he did it\n> said he\n*bold* unhelpful he\nlast"
        let tree = blocks([
            line([run("he did it")]),
            ["kind": "quote", "depth": 1, "blocks": [line([run("said he")])]],
            line(span("*", "bold", "bold") + [run(" unhelpful he")]),
            line([run("last")])
        ])
        // "he" of the quote; "ld* un" through the bold's end into a word; "he\nla" over two lines
        let spans = [spoiler(17, 19), spoiler(23, 29), spoiler(37, 42)]
        let pieces = MessageStyling.pieces(tree, spans: StyledSpans(spans, in: body), ink: ink)
        XCTAssertEqual(veiledWords(pieces).joined(separator: "|"), "he|ld*| un|he|la")
        XCTAssertTrue(pieces.contains(where: \.isVeiled))
        XCTAssertFalse(pieces.map(\.unveiled).contains(where: \.isVeiled))
    }
}
