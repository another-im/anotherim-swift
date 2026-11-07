import AnotherDesign
import SwiftUI

/// A message in one line: "You: ", the kind's symbol, the text. The kind's
/// symbol and words come from the model, one place for every screen.
public struct Snippet: View {
    let text: String
    let symbol: String?
    let prefix: Text?

    /// `prefix` is drawn as given: "You: ", or a red "Draft: ".
    public init(_ text: String, symbol: String? = nil, prefix: Text? = nil) {
        (self.text, self.symbol, self.prefix) = (text, symbol, prefix)
    }

    public var body: some View {
        var line = prefix ?? Text(verbatim: "")
        if let symbol { line = line + Text(Image(systemName: symbol)) + Text(verbatim: " ") }
        return line + Text(verbatim: text)
    }
}

/// A quoted message: a bar in the author's colour, the author, the message in
/// a line, its picture if it has one.
public struct QuoteView: View {
    let author: String
    let tint: Color
    let snippet: Snippet
    let thumbnail: Image?
    let filled: Bool

    /// `filled` draws its own background, as inside a bubble; a bar above the
    /// composer leaves it to the bar.
    public init(author: String, tint: Color, snippet: Snippet, thumbnail: Image? = nil, filled: Bool = true) {
        (self.author, self.tint, self.snippet, self.thumbnail, self.filled) = (author, tint, snippet, thumbnail, filled)
    }

    public var body: some View {
        HStack(spacing: Space.small) {
            Capsule().fill(tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: author).font(.quoteAuthor).foregroundStyle(tint)
                snippet.font(.quoteText).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let thumbnail {
                thumbnail.resizable().scaledToFill()
                    .frame(width: 36, height: 36)
                    .clipShape(.rect(cornerRadius: 6))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(filled ? Space.small : 0)
        .background(filled ? AnyShapeStyle(.quoteBackground) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
