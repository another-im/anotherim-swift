import Foundation
import SwiftUI

/// What a bubble draws for a styled body, worked out once per row: the
/// lines of runs between two frames as one text (so they select and wrap
/// as one), a preformatted block, or a quotation of pieces.
enum StyledPiece: Equatable {
    case text(AttributedString)
    /// The lines between the fences, and what followed the opening fence.
    case pre(lang: String, text: String)
    /// `depth` 1 for the outermost.
    indirect case quote(depth: Int, [StyledPiece])
}

/// The colours baked into a styled body's text: a directive's, stepped
/// back (anotherim-js `.marker`, opacity 0.55), and a mention's. An
/// address is underlined where it is in the words' own colour. `veil` is
/// the wash over a spoiler's words.
struct StyledInk {
    let marker: Color
    let mention: Color
    var underlinesLinks = false
    var veil = Color.primary.opacity(0.3)
}

/// A mention's words and whom they open (`BodyLinks.mentionURL`).
struct StyledMention: Equatable {
    let words: String
    var link: URL?
}

/// What stands over a piece of a styled line.
enum StyledMark {
    case mention(StyledMention)
    case address(URL)
    case span(BodyLinks.SpanMark)
}

/// A row's hidden links and spoilers for its styled lines. The tree has no
/// offsets into the body, but its lines are the body's, in order: each is
/// found again in the body past the one before it, and the spans that
/// reach into it are cut to it. anotherim-js looks for a span's words as
/// for a mention's, which shows a spoiler that ends inside a word and
/// hides every other place the same words stand in.
final class StyledSpans {
    private let body: String
    private let spans: [BodyLinks.Span]
    private var at: String.Index

    init?(_ spans: [TackyTypes.Span], in body: String) {
        let found = BodyLinks.spans(spans, in: body)
        guard !found.isEmpty else { return nil }
        self.body = body
        self.spans = found
        at = body.startIndex
    }

    /// The spans over the next line of the tree, in its characters.
    func take(_ line: [Character]) -> [(range: Range<Int>, mark: BodyLinks.SpanMark)] {
        guard !line.isEmpty, let place = body.range(of: String(line), options: .literal, range: at ..< body.endIndex) else { return [] }
        at = place.upperBound
        return spans.compactMap { span in
            let range = span.range.clamped(to: place)
            guard !range.isEmpty else { return nil }
            let low = body.distance(from: place.lowerBound, to: range.lowerBound)
            let high = min(low + body.distance(from: range.lowerBound, to: range.upperBound), line.count)
            return low < high ? (low ..< high, span.mark) : nil
        }
    }
}

extension StyledPiece {
    var isVeiled: Bool {
        switch self {
        case .text(let text): BodyLinks.isVeiled(text)
        case .pre: false
        case .quote(_, let pieces): pieces.contains(where: \.isVeiled)
        }
    }

    /// The piece with its spoilers shown.
    var unveiled: StyledPiece {
        switch self {
        case .text(let text): .text(BodyLinks.unveiled(text))
        case .pre: self
        case let .quote(depth, pieces): .quote(depth: depth, pieces.map(\.unveiled))
        }
    }
}

extension MessageStyling {
    /// The tree in pieces, a mention's words in bold and tinted where they
    /// stand outside code (`mentionRanges`), the addresses as links. `lead` goes before the first
    /// line: a `/me ` row's tree is parsed from the words after the
    /// command, which the bubble still shows as written. `spans` are the
    /// row's hidden links and spoilers, laid over the lines they stand in.
    static func pieces(
        _ blocks: [TackyTypes.StyledBlock],
        mentions: [StyledMention] = [],
        spans: StyledSpans? = nil,
        ink: StyledInk,
        lead: String = ""
    ) -> [StyledPiece] {
        var out: [StyledPiece] = []
        var lines: [AttributedString] = []
        var lead = lead.isEmpty ? nil : AttributedString(lead)
        func flush() {
            guard !lines.isEmpty else { return }
            var text = lines[0]
            for line in lines.dropFirst() {
                text.append(AttributedString("\n"))
                text.append(line)
            }
            out.append(.text(text))
            lines = []
        }
        for block in blocks {
            switch block.kind {
            case "pre":
                flush()
                // A frame first: the command on a line of its own above it.
                if let lead { out.append(.text(lead)) }
                out.append(.pre(lang: block.lang ?? "", text: block.text ?? ""))

            case "quote":
                flush()
                if let lead { out.append(.text(lead)) }
                out.append(.quote(depth: block.depth ?? 1, pieces(block.blocks ?? [], mentions: mentions, spans: spans, ink: ink)))

            default:
                var line = lead ?? AttributedString()
                line.append(self.line(block.runs ?? [], mentions: mentions, spans: spans, ink: ink))
                lines.append(line)
            }
            lead = nil
        }
        flush()
        return out
    }

    /// One line of runs. A mention and an address are looked for over the
    /// line's whole text, so words that run through a styled span are still
    /// found; a `mono` run is blanked first, and a directive too for a
    /// mention, so neither reaches into code nor swallows the `*` that
    /// closes a span. A mention wins over an address it overlaps, a span
    /// (`StyledSpans`) over both.
    static func line(_ runs: [TackyTypes.StyledRun], mentions: [StyledMention], spans: StyledSpans? = nil, ink: StyledInk) -> AttributedString {
        let pieces = runs.map { Array($0.text) }
        let over = spans?.take(pieces.flatMap(\.self)) ?? []
        let outsideCode = zip(runs, pieces).flatMap { run, characters in
            run.styles.contains("mono") ? Array(repeating: " ", count: characters.count) : characters
        }
        var found: [(range: Range<Int>, mention: StyledMention)] = []
        if !mentions.isEmpty {
            let plain = zip(runs, pieces).flatMap { run, characters in
                run.marker || run.styles.contains("mono") ? Array(repeating: " ", count: characters.count) : characters
            }
            found = mentionPlaces(in: plain, words: mentions.map(\.words)).map { ($0.range, mentions[$0.word]) }
                .filter { place in !over.contains { $0.range.overlaps(place.range) } }
        }
        // found and the addresses each in order and apart, so one walk over each
        var next = 0
        let addresses = BodyLinks.addressOffsets(in: String(outsideCode)).sorted { $0.range.lowerBound < $1.range.lowerBound }.filter { address in
            while next < found.count, found[next].range.upperBound <= address.range.lowerBound { next += 1 }
            return !(next < found.count && found[next].range.overlaps(address.range)) && !over.contains { $0.range.overlaps(address.range) }
        }
        let marks = (found.map { (range: $0.range, mark: StyledMark.mention($0.mention)) }
            + addresses.map { (range: $0.range, mark: StyledMark.address($0.url)) }
            + over.map { (range: $0.range, mark: StyledMark.span($0.mark)) })
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
        var out = AttributedString()
        var at = 0
        var first = 0
        for (run, characters) in zip(runs, pieces) {
            let from = at
            at += characters.count
            while first < marks.count, marks[first].range.upperBound <= from { first += 1 }
            var over = first
            var cuts = Set([0, characters.count])
            while over < marks.count, marks[over].range.lowerBound < at {
                cuts.insert(max(marks[over].range.lowerBound - from, 0))
                cuts.insert(min(marks[over].range.upperBound - from, characters.count))
                over += 1
            }
            var mark = first
            let bounds = cuts.sorted()
            for (low, high) in zip(bounds, bounds.dropFirst()) where low < high {
                while mark < over, marks[mark].range.upperBound <= from + low { mark += 1 }
                let hit = mark < over && marks[mark].range.contains(from + low) ? marks[mark] : nil
                out.append(AttributedString(String(characters[low ..< high]), attributes: attributes(run, mark: hit?.mark, ink: ink)))
            }
        }
        return out
    }

    /// A run's spans as presentation intents, which the text's own font
    /// (the reader's size, the Mac's type) is drawn in: bold, italic,
    /// struck through, monospaced. A style not known is ignored, the text kept.
    static func attributes(_ run: TackyTypes.StyledRun, mark: StyledMark?, ink: StyledInk) -> AttributeContainer {
        var intent: InlinePresentationIntent = []
        for style in run.styles {
            switch style {
            case "bold": intent.insert(.stronglyEmphasized)
            case "italic": intent.insert(.emphasized)
            case "strike": intent.insert(.strikethrough)
            case "mono": intent.insert(.code)
            default: break
            }
        }
        var container = AttributeContainer()
        switch mark {
        case .mention(let mention):
            intent.insert(.stronglyEmphasized)
            container.foregroundColor = ink.mention
            container.link = mention.link

        case .address(let address):
            container.link = address
            container.foregroundColor = ink.mention
            if ink.underlinesLinks { container.underlineStyle = .single }

        case .span(let mark):
            container = BodyLinks.attributes(mark, ink: ink)

        case nil:
            if run.marker { container.foregroundColor = ink.marker }
        }
        if !intent.isEmpty {
            container.inlinePresentationIntent = intent
        }
        return container
    }
}

// MARK: Faces
extension MessageStyling {
    /// The text with each span's face at the reader's size now: the
    /// bubble's SF Rounded has no italic and takes no `code` intent, so a
    /// run in either gets a face of its own (SF italic; SF Mono at 0.94 of
    /// the words, anotherim-js `.s-mono`). Done where the text is drawn,
    /// never kept, so a change of size or the Mac's type reaches it.
    @MainActor static func faced(_ text: AttributedString) -> AttributedString {
        var out = text
        for run in text.runs {
            guard let intent = run.inlinePresentationIntent, !intent.isDisjoint(with: [.stronglyEmphasized, .emphasized, .code]) else { continue }
            out[run.range].font = face(intent)
        }
        return out
    }

    @MainActor static func face(_ intent: InlinePresentationIntent) -> Font {
        let code = intent.contains(.code)
        let italic = intent.contains(.emphasized)
        let base = code ? SharedStyle.Fonts.messageCode : SharedStyle.Fonts.messageText
        let font = intent.contains(.stronglyEmphasized) ? base.bold() : base
        return italic ? font.italic() : font
    }
}
