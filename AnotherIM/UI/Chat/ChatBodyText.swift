import SwiftUI

/// A bubble's words: libtacky's styled tree (`MessageStyling`) while "Format text" is on and the row has one,
/// else the body as written. Turning the setting over has the list measure every row again.
struct ChatBodyText: View {
    @AppStorage(MessageStyling.defaultsKey) private var stylingOn = true

    let plain: AttributedString
    let styled: [StyledPiece]?
    let color: Color
    /// a quotation's rule
    let rule: Color

    var body: some View {
        if stylingOn, let styled {
            ChatStyledPieces(pieces: styled, color: color, rule: rule)
        } else {
            ChatBodyLines(text: plain, color: color)
        }
    }
}

/// the styled pieces, one under another; a quotation draws its own pieces so quotes nest
struct ChatStyledPieces: View {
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

/// lines of words; a preformatted block in a frame with its language over it, wrapped rather than widening the
/// bubble; a quotation behind a rule
private struct ChatStyledPiece: View {
    @Environment(\.displayScale) private var displayScale

    let piece: StyledPiece
    let color: Color
    let rule: Color

    var body: some View {
        switch piece {
        case .text(let text):
            ChatBodyLines(text: MessageStyling.faced(text), color: color)

        case let .pre(lang, text):
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                if !lang.isEmpty {
                    Text(verbatim: lang)
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(color.opacity(0.7))
                        .lineLimit(1)
                }
                ChatBodyLines(text: AttributedString(text), color: color, font: SharedStyle.Fonts.messageCode)
            }
            .padding(.vertical, SharedStyle.Space.x6)
            .padding(.horizontal, SharedStyle.Space.x8)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous)
                    .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: SharedStyle.Size.hairline / displayScale)
            }
            .padding(.vertical, SharedStyle.Space.x4)

        case let .quote(_, pieces):
            ChatStyledPieces(pieces: pieces, color: color, rule: rule)
                .padding(.leading, SharedStyle.Space.x12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(rule)
                        .frame(width: ChatQuote.barWidth)
                }
                .padding(.vertical, SharedStyle.Space.x2)
        }
    }
}

/// words in the message's type at the reader's size; a drag selects them on the mac, not on a phone's list
/// (style guide 4в8)
struct ChatBodyLines: View {
    let text: AttributedString
    let color: Color
    var font = SharedStyle.Fonts.messageText

    var body: some View {
        let lines = Text(text)
            .font(font)
            .foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
        if SharedStyle.isMac {
            lines.textSelection(.enabled)
        } else {
            lines
        }
    }
}
