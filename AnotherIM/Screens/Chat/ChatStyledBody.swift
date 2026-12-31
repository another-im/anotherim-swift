import SwiftUI

/// A bubble's words: the styled tree libtacky parsed (`MessageStyling`)
/// where the row has one and the reader keeps "Format text" on, else the
/// body as written (anotherim-js message-row.ts `#body`). Turning the
/// setting over has the list measure every row again, the ones off screen
/// too (`ChatScreen`'s `measureToken`).
struct ChatMessageBodyText: View {
    @AppStorage(MessageStyling.defaultsKey) private var stylingOn = true

    let plain: AttributedString
    let styled: [StyledPiece]?
    /// The words' colour, and the quote's rule.
    let color: Color
    let rule: Color

    var body: some View {
        if stylingOn, let styled {
            ChatStyledBody(pieces: styled, color: color, rule: rule)
        } else {
            ChatStyledText(text: plain, color: color)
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
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                if !lang.isEmpty {
                    Text(verbatim: lang)
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(color.opacity(0.7))
                }
                Text(verbatim: text)
                    .font(SharedStyle.Fonts.messageCode)
                    .foregroundStyle(color)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
            }
            .padding(.vertical, SharedStyle.Space.x6)
            .padding(.horizontal, SharedStyle.Space.x8)
            // A wash of the words' own colour: neutral on either bubble.
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SharedStyle.Radius.x8, style: .continuous)
                    .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: 1 / displayScale)
            }
            .padding(.vertical, SharedStyle.Space.x4)

        case let .quote(_, pieces):
            ChatStyledBody(pieces: pieces, color: color, rule: rule)
                .padding(.leading, SharedStyle.Space.x12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(rule)
                        .frame(width: 3)
                }
                .padding(.vertical, SharedStyle.Space.x2)
        }
    }
}

extension EnvironmentValues {
    /// some of a bubble's words are a spoiler's, not shown yet
    @Entry var chatWordsVeiled = false
}

/// Lines of words in the bubble's type: a run's spans are its presentation
/// intents, drawn in this font at the reader's size. A spoiler's words are
/// not said aloud nor selected until shown.
struct ChatStyledText: View {
    @Environment(\.chatWordsVeiled) private var veiled
    @Environment(\.openURL) private var openURL

    let text: AttributedString
    let color: Color

    var body: some View {
        if veiled, BodyLinks.isVeiled(text) {
            words
                .accessibilityLabel(BodyLinks.spoken(text))
                .accessibilityAction(named: ChatSpoilerCover.showWord) {
                    if let url = BodyLinks.veilURL { openURL(url) }
                }
        } else {
            words.textSelection(.enabled)
        }
    }

    private var words: some View {
        Text(text)
            .font(SharedStyle.Fonts.messageText)
            .foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            // a quote shares its height with the words under it: neither gives up a line of its own
            .fixedSize(horizontal: false, vertical: true)
    }
}
