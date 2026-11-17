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
/// back (anotherim-js `.marker`, opacity 0.55), and a mention's.
struct StyledInk {
    let marker: Color
    let mention: Color
}

extension MessageStyling {
    /// The tree in pieces, a mention's words in bold and tinted where they
    /// stand outside code (`mentionRanges`). `lead` goes before the first
    /// line: a `/me ` row's tree is parsed from the words after the
    /// command, which the bubble still shows as written.
    static func pieces(
        _ blocks: [TackyTypes.StyledBlock],
        mentions: [String] = [],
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
                out.append(.quote(depth: block.depth ?? 1, pieces(block.blocks ?? [], mentions: mentions, ink: ink)))

            default:
                var line = lead ?? AttributedString()
                line.append(self.line(block.runs ?? [], mentions: mentions, ink: ink))
                lines.append(line)
            }
            lead = nil
        }
        flush()
        return out
    }

    /// One line of runs. A mention is looked for over the line's whole
    /// text, so words that run through a styled span are still found; a
    /// `mono` run and a directive are blanked first, so a mention never
    /// reaches into code or swallows the `*` that closes a span.
    static func line(_ runs: [TackyTypes.StyledRun], mentions: [String], ink: StyledInk) -> AttributedString {
        let pieces = runs.map { Array($0.text) }
        var found: [Range<Int>] = []
        if !mentions.isEmpty {
            let plain = zip(runs, pieces).flatMap { run, characters in
                run.marker || run.styles.contains("mono") ? Array(repeating: " ", count: characters.count) : characters
            }
            found = mentionRanges(in: plain, words: mentions)
        }
        var out = AttributedString()
        var at = 0
        for (run, characters) in zip(runs, pieces) {
            let from = at
            at += characters.count
            var cuts = Set([0, characters.count])
            for range in found where range.lowerBound < at && from < range.upperBound {
                cuts.insert(max(range.lowerBound - from, 0))
                cuts.insert(min(range.upperBound - from, characters.count))
            }
            let bounds = cuts.sorted()
            for (low, high) in zip(bounds, bounds.dropFirst()) where low < high {
                let inMention = found.contains { $0.contains(from + low) }
                out.append(AttributedString(String(characters[low ..< high]), attributes: attributes(run, inMention: inMention, ink: ink)))
            }
        }
        return out
    }

    /// A run's spans as presentation intents, which the text's own font
    /// (the reader's size, the Mac's type) is drawn in: bold, italic,
    /// struck through, monospaced. A style not known is ignored, the text kept.
    static func attributes(_ run: TackyTypes.StyledRun, inMention: Bool, ink: StyledInk) -> AttributeContainer {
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
        if inMention {
            intent.insert(.stronglyEmphasized)
            container.foregroundColor = ink.mention
        } else if run.marker {
            container.foregroundColor = ink.marker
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
        let font = SharedStyle.Fonts.scaled(
            code ? 15 : 16,
            weight: intent.contains(.stronglyEmphasized) ? .bold : .regular,
            design: code ? .monospaced : (italic ? .default : .rounded),
            relativeTo: .callout
        )
        return italic ? font.italic() : font
    }
}
