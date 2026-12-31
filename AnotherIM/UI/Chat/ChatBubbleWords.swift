import os
import SwiftUI
import UIKit

/// What a bubble's words end in: lines of text, whose last line may leave room for the time, or a block (a quotation,
/// code, a line with a glyph) that counts by its whole width.
enum ChatBubbleTail {
    case words(AttributedString)
    case block
}

/// The bubble's content with the time after it, its last subview: at the end of the last line where it fits, the bubble
/// growing for it up to its limit, else on a line of its own (as Telegram). Laid across the bubble
/// (`ChatBubbleSpans.fitted`), the time at its trailing edge.
struct ChatBubbleWords: Layout {
    private let tail: ChatBubbleTail
    private let faces: ChatLastLine.Faces
    private let lastLine: ChatLastLine

    @MainActor
    init(tail: ChatBubbleTail, lastLine: ChatLastLine) {
        self.tail = tail
        self.lastLine = lastLine
        faces = ChatLastLine.Faces(words: SharedStyle.Fonts.messageTextUIFont, code: SharedStyle.Fonts.messageCodeUIFont)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let laid = laid(within: proposal.width ?? .infinity, subviews)
        return CGSize(width: laid.width, height: laid.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        guard let time = subviews.last else { return }
        let width = max(proposal.width ?? bounds.width, bounds.width)
        let laid = laid(within: width, subviews)
        var top = bounds.minY
        for (subview, size) in zip(subviews.dropLast(), laid.parts) {
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(size))
            top += size.height + SharedStyle.Space.x4
        }
        time.place(at: CGPoint(x: bounds.minX + width, y: bounds.minY + laid.height), anchor: .bottomTrailing, proposal: ProposedViewSize(laid.time))
    }

    private struct Laid {
        var parts: [CGSize] = []
        var time = CGSize.zero
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func laid(within limit: CGFloat, _ subviews: Subviews) -> Laid {
        var laid = Laid()
        guard let time = subviews.last else { return laid }
        let room = ProposedViewSize(width: limit.isFinite ? limit : nil, height: nil)
        laid.time = time.sizeThatFits(.unspecified)
        laid.parts = subviews.dropLast().map { $0.sizeThatFits(room) }
        laid.width = laid.parts.map(\.width).max() ?? 0
        laid.height = laid.parts.reduce(0) { $0 + $1.height } + SharedStyle.Space.x4 * CGFloat(max(laid.parts.count - 1, 0))
        let needed = SharedStyle.Bubble.gap + laid.time.width
        // the width comes back rounded to the screen's pixels
        let fits = limit + 0.5
        // the list asks for the narrowest row too: no line is measured in a width with no room for the time alone
        if needed <= fits, let words = subviews.dropLast().last, let size = laid.parts.last,
           let end = end(of: words, size, within: limit), end + needed <= fits {
            laid.width = max(laid.width, end + needed)
            laid.height = max(laid.height, laid.time.height)
        } else {
            if laid.time.width > fits { laid.time = time.sizeThatFits(ProposedViewSize(width: limit, height: nil)) }
            laid.width = max(laid.width, laid.time.width)
            laid.height += laid.time.height
        }
        return laid
    }

    /// where the last line ends, nil where it is read from the right and the time has no place on it
    private func end(of words: LayoutSubview, _ size: CGSize, within limit: CGFloat) -> CGFloat? {
        guard case .words(let text) = tail else { return size.width }
        let lines = words.dimensions(in: ProposedViewSize(width: limit.isFinite ? limit : nil, height: nil))
        if lines[.firstTextBaseline] == lines[.lastTextBaseline] {
            return ChatLastLine.isReadFromTheRight(text.characters) ? nil : size.width
        }
        return lastLine.end(of: text, taking: size.width, within: limit, faces)
    }
}

/// The last line of a bubble's words, which SwiftUI's text does not tell: its paragraph laid out by TextKit in the same
/// faces and by the same rule for breaking lines. Kept with the row (`ChatBubbleRow`), which is laid out many times over.
struct ChatLastLine {
    struct Faces {
        let words: UIFont
        let code: UIFont
    }

    private struct Kept {
        let size: CGFloat
        let widths: ClosedRange<CGFloat>
        let end: CGFloat?
    }

    private let kept = OSAllocatedUnfairLock<Kept?>(initialState: nil)

    /// the lines are the same at any width from the one the words take (it comes back rounded to the screen's pixels) to
    /// the one they were given
    func end(of text: AttributedString, taking taken: CGFloat, within width: CGFloat, _ faces: Faces) -> CGFloat? {
        let size = faces.words.pointSize
        if let kept = kept.withLock(\.self), kept.size == size, kept.widths.contains(width) { return kept.end }
        let end = Self.end(of: text, within: width, faces)
        kept.withLock { $0 = Kept(size: size, widths: min(taken - 0.5, width)...width, end: end) }
        return end
    }

    /// where it ends, nil where it is read from the right
    static func end(of text: AttributedString, within width: CGFloat, _ faces: Faces) -> CGFloat? {
        let start = text.characters.lastIndex(where: \.isNewline).map { text.characters.index(after: $0) } ?? text.startIndex
        let storage = NSTextStorage()
        for run in text[start...].runs {
            storage.append(NSAttributedString(
                string: String(text.characters[run.range]), attributes: [.font: face(run.inlinePresentationIntent ?? [], faces)]
            ))
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakStrategy = .standard
        storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        guard manager.numberOfGlyphs > 0 else { return 0 }
        var glyphs = NSRange()
        let line = manager.lineFragmentUsedRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: &glyphs)
        let words = (storage.string as NSString).substring(with: manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        return isReadFromTheRight(words) ? nil : line.width
    }

    /// any letter of a script written from the right
    static func isReadFromTheRight(_ words: some Sequence<Character>) -> Bool {
        words.contains { character in
            character.unicodeScalars.contains { scalar in
                switch scalar.value {
                case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFE, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
                default: false
                }
            }
        }
    }

    private static func face(_ intent: InlinePresentationIntent, _ faces: Faces) -> UIFont {
        let font = intent.contains(.code) ? faces.code : faces.words
        var traits = font.fontDescriptor.symbolicTraits
        if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
        if intent.contains(.emphasized) { traits.insert(.traitItalic) }
        guard traits != font.fontDescriptor.symbolicTraits, let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: 0)
    }
}
