import AnotherDesign
import AnotherModels
import Foundation
import SwiftUI

/// A message's words: XEP-0393 styling as libtacky parsed it (bold,
/// italic, strike, code, quotes, code blocks), links found in the text, and
/// mentions marked. Selectable on the Mac. `trailer` closes the last
/// line (the footer's clear copy) when the words end in one.
struct BodyText: View {
    let message: MessageItem
    let ink: Color
    var trailer: Text?

    var body: some View {
        Group {
            if let blocks = message.styled, !blocks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                        BlockView(block: block, ink: ink, trailer: index == blocks.count - 1 ? trailer : nil)
                    }
                }
            } else {
                Text(Self.plain(message.body, mentions: message.mentions, ink: ink)) + (trailer ?? Text(verbatim: ""))
            }
        }
        .font(.messageBody)
        .foregroundStyle(ink)
        .tint(ink)
        #if os(macOS)
        .textSelection(.enabled)
        #endif
    }

    /// The words end in a line of text (not a quote or a code block).
    static func endsInLine(_ message: MessageItem) -> Bool {
        guard let last = message.styled?.last else { return true }
        if case .plain = last { return true }
        return false
    }

    /// The words' first letter is Hebrew or Arabic script (and so, by the
    /// Unicode rules, their paragraph runs right to left).
    static func isRightToLeft(_ body: String) -> Bool {
        guard let first = body.unicodeScalars.first(where: \.properties.isAlphabetic) else { return false }
        switch first.value {
        case 0x0590 ... 0x08FF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFF: return true
        default: return false
        }
    }

    /// Plain words with their links and mentions (code points into the body).
    static func plain(_ body: String, mentions: [Mention], ink: Color) -> AttributedString {
        var text = AttributedString(body)
        linkify(&text)
        let scalars = Array(body.unicodeScalars)
        for mention in mentions where mention.range.upperBound <= scalars.count && !mention.range.isEmpty {
            let prefix = String(String.UnicodeScalarView(scalars[..<mention.range.lowerBound]))
            let inner = String(String.UnicodeScalarView(scalars[mention.range]))
            let start = text.index(text.startIndex, offsetByCharacters: prefix.count)
            let end = text.index(start, offsetByCharacters: inner.count)
            text[start ..< end].font = .messageBody.weight(.semibold)
            text[start ..< end].backgroundColor = ink.opacity(0.12)
        }
        return text
    }

    /// Links the text names (http, mail, xmpp) become tappable.
    static func linkify(_ text: inout AttributedString) {
        let string = String(text.characters)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        let whole = NSRange(string.startIndex..., in: string)
        for match in detector.matches(in: string, range: whole) {
            guard let url = match.url, let range = Range(match.range, in: string) else { continue }
            let offset = string.distance(from: string.startIndex, to: range.lowerBound)
            let length = string.distance(from: range.lowerBound, to: range.upperBound)
            let start = text.index(text.startIndex, offsetByCharacters: offset)
            let end = text.index(start, offsetByCharacters: length)
            text[start ..< end].link = url
            text[start ..< end].underlineStyle = .single
        }
        let xmpp = /xmpp:[^\s]+/
        for match in string.matches(of: xmpp) {
            guard let url = URL(string: String(match.output)) else { continue }
            let offset = string.distance(from: string.startIndex, to: match.range.lowerBound)
            let start = text.index(text.startIndex, offsetByCharacters: offset)
            let end = text.index(start, offsetByCharacters: match.output.count)
            text[start ..< end].link = url
        }
    }
}

private struct BlockView: View {
    let block: StyledBlock
    let ink: Color
    var trailer: Text?

    var body: some View {
        switch block {
        case .plain(let runs):
            Text(Self.line(runs, ink: ink)) + (trailer ?? Text(verbatim: ""))

        case .quote(let blocks):
            HStack(alignment: .top, spacing: Space.small) {
                RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.5)).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, inner in
                        BlockView(block: inner, ink: ink)
                    }
                }
                .foregroundStyle(ink.opacity(0.8))
            }
            .fixedSize(horizontal: false, vertical: true)

        case .pre(let code):
            ScrollView(.horizontal) {
                Text(verbatim: code).font(.messageBody.monospaced()).padding(Space.small)
            }
            .background(ink.opacity(0.08), in: .rect(cornerRadius: 6))
        }
    }

    static func line(_ runs: [StyledRun], ink: Color) -> AttributedString {
        var line = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            var font = Font.messageBody
            if run.styles.contains(.mono) { font = font.monospaced() }
            if run.styles.contains(.bold) { font = font.bold() }
            if run.styles.contains(.italic) { font = font.italic() }
            piece.font = font
            if run.styles.contains(.strike) { piece.strikethroughStyle = .single }
            if run.styles.contains(.mono) { piece.backgroundColor = ink.opacity(0.08) }
            if run.marker { piece.foregroundColor = ink.opacity(0.4) }
            if !run.styles.contains(.mono) { BodyText.linkify(&piece) }
            line += piece
        }
        return line
    }
}
