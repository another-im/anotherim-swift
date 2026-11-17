import SwiftUI

/// A bubble's words: the styled tree libtacky parsed (`MessageStyling`)
/// where the row has one and the reader keeps "Format text" on, else the
/// body as written (anotherim-js message-row.ts `#body`). Turning the
/// setting over draws every row on screen again, measured anew.
struct ChatMessageBodyText: View {
    @AppStorage(MessageStyling.defaultsKey) private var stylingOn = true
    @Environment(\.scrollEngineRowResized) private var rowResized

    let plain: AttributedString
    let styled: [StyledPiece]?
    /// The words' colour, and the quote's rule.
    let color: Color
    let rule: Color

    var body: some View {
        Group {
            if stylingOn, let styled {
                ChatStyledBody(pieces: styled, color: color, rule: rule)
            } else {
                ChatStyledText(text: plain, color: color)
            }
        }
        .onChange(of: stylingOn) {
            if styled != nil { rowResized() }
        }
    }
}

/// The pieces of a styled body, one under another.
struct ChatStyledBody: View {
    let pieces: [StyledPiece]
    let color: Color
    let rule: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                ChatStyledPiece(piece: piece, color: color, rule: rule)
            }
        }
    }
}

/// One piece: lines of text; a preformatted block in a frame, its language
/// as a small label over it, its lines wrapped rather than the bubble
/// widened (anotherim-js styled.ts `.pre`, `white-space: pre-wrap`); a
/// quotation behind a rule, its own pieces drawn by the same rule, so
/// quotes nest (`.bq`).
private struct ChatStyledPiece: View {
    @Environment(\.displayScale) private var displayScale

    let piece: StyledPiece
    let color: Color
    let rule: Color

    var body: some View {
        switch piece {
        case .text(let text):
            ChatStyledText(text: MessageStyling.faced(text), color: color)

        case let .pre(lang, text):
            VStack(alignment: .leading, spacing: 2) {
                if !lang.isEmpty {
                    Text(verbatim: lang)
                        .font(SharedStyle.Fonts.sub1)
                        .foregroundStyle(color.opacity(0.7))
                }
                Text(verbatim: text)
                    .font(SharedStyle.Fonts.scaled(15, design: .monospaced, relativeTo: .callout))
                    .foregroundStyle(color)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            // A wash of the words' own colour: neutral on either bubble.
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: 1 / displayScale)
            }
            .padding(.vertical, 4)

        case let .quote(_, pieces):
            ChatStyledBody(pieces: pieces, color: color, rule: rule)
                .padding(.leading, 11)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(rule)
                        .frame(width: 3)
                }
                .padding(.vertical, 2)
        }
    }
}

/// Lines of words in the bubble's type: a run's spans are its presentation
/// intents, drawn in this font at the reader's size.
struct ChatStyledText: View {
    let text: AttributedString
    let color: Color

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.body2)
            .foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .textSelection(.enabled)
    }
}
