import SwiftUI

// MARK: - Shape

/// The bubble: rounded, its corners on the author's side less so where the author's bubble above or below
/// joins it (`SharedStyle.Radius`).
struct ChatBubbleShape: Shape {
    var isOwn = false
    var joinsAbove = false
    var joinsBelow = false

    func path(in rect: CGRect) -> Path {
        let round = SharedStyle.Radius.x16
        let top = joinsAbove ? SharedStyle.Radius.x8 : round
        let bottom = joinsBelow ? SharedStyle.Radius.x8 : round
        let radii = isOwn
            ? RectangleCornerRadii(topLeading: round, bottomLeading: round, bottomTrailing: bottom, topTrailing: top)
            : RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: round, topTrailing: round)
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }
}

// MARK: - Column

/// A part laid across the bubble's whole width, not in its own: `natural` (the foot, the quote) adds to the bubble the
/// width it has with all the room there is, `fitted` (the words and their time) the width it has in the column's limit.
struct ChatBubbleSpans: LayoutValueKey {
    enum Mode {
        case natural, fitted
    }

    static let defaultValue: Mode? = nil
}

/// The inside of a bubble, top to bottom: each part at the leading edge in its own width, the bubble as wide as
/// the widest; a spanning part counts its natural width, then spans the whole, so a short bubble is not widened
/// to the column's limit.
struct ChatBubbleColumn: Layout {
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let width = columnWidth(proposal, subviews)
        let inner = ProposedViewSize(width: width, height: nil)
        let height = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(inner).height }
        return CGSize(width: width, height: height + spacing * CGFloat(max(subviews.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        let inner = ProposedViewSize(width: bounds.width, height: nil)
        var top = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(inner)
            let width = subview[ChatBubbleSpans.self] != nil ? bounds.width : min(size.width, bounds.width)
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: size.height))
            top += size.height + spacing
        }
    }

    private func columnWidth(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let limit = proposal.width
        var width = CGFloat.zero
        for subview in subviews {
            if subview[ChatBubbleSpans.self] == .natural {
                let natural = subview.sizeThatFits(.unspecified).width
                width = max(width, limit.map { min(natural, $0) } ?? natural)
            } else {
                width = max(width, subview.sizeThatFits(ProposedViewSize(width: limit, height: nil)).width)
            }
        }
        return width
    }
}

/// The bubble's foot: the reactions, then the time and the marks at the trailing edge, on one line while they fit, else
/// the marks under the reactions; either part may be missing.
struct ChatBubbleFoot: Layout {
    private let gap = SharedStyle.Space.x4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let natural = subviews.map { $0.sizeThatFits(.unspecified) }
        let line = lineWidth(natural)
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: line, height: 0)).width
        if line <= width {
            return CGSize(width: width, height: natural.map(\.height).max() ?? 0)
        }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + gap * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        let natural = subviews.map { $0.sizeThatFits(.unspecified) }
        guard lineWidth(natural) > bounds.width else {
            var left = bounds.minX
            for (subview, size) in zip(subviews, natural) {
                let isLast = subview == subviews.last
                subview.place(at: CGPoint(x: left, y: bounds.midY), anchor: .leading, proposal: isLast ? ProposedViewSize(width: bounds.maxX - left, height: nil) : .unspecified)
                left += size.width + 2 * gap
            }
            return
        }
        var top = bounds.minY
        for subview in subviews {
            let inner = ProposedViewSize(width: bounds.width, height: nil)
            subview.place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: inner)
            top += subview.sizeThatFits(inner).height + gap
        }
    }

    private func lineWidth(_ natural: [CGSize]) -> CGFloat {
        natural.reduce(0) { $0 + $1.width + gap }
    }
}

/// Pieces one after another at their own widths, going to the next line where one ends; a piece wider than a whole line
/// is given the line.
struct ChatBubbleLines: Layout {
    let alignment: HorizontalAlignment
    private let gap = SharedStyle.Space.x4

    private struct Line {
        var pieces: [(index: Int, size: CGSize)] = []
        var size = CGSize.zero
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let lines = lines(within: proposal.width ?? .infinity, subviews)
        return CGSize(
            width: lines.map(\.size.width).max() ?? 0,
            height: lines.reduce(0) { $0 + $1.size.height } + gap * CGFloat(max(lines.count - 1, 0))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        var top = bounds.minY
        for line in lines(within: bounds.width, subviews) {
            var left = alignment == .trailing ? bounds.maxX - line.size.width : bounds.minX
            for (index, size) in line.pieces {
                subviews[index].place(at: CGPoint(x: left, y: top + line.size.height / 2), anchor: .leading, proposal: ProposedViewSize(size))
                left += size.width + gap
            }
            top += line.size.height + gap
        }
    }

    private func lines(within width: CGFloat, _ subviews: Subviews) -> [Line] {
        // the bounds come back rounded to the screen's pixels
        let limit = width + 0.5
        var lines: [Line] = []
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > limit { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            var line = lines.popLast() ?? Line()
            if !line.pieces.isEmpty, line.size.width + gap + size.width > limit {
                lines.append(line)
                line = Line()
            }
            line.size.width += size.width + (line.pieces.isEmpty ? 0 : gap)
            line.size.height = max(line.size.height, size.height)
            line.pieces.append((index, size))
            lines.append(line)
        }
        return lines
    }
}

/// The bubble's column: at most as wide as a bubble may be (`SharedStyle.Bubble.widest`), at its own side.
struct ChatBubbleWidth: Layout {
    let isOwn: Bool
    /// what the row takes of the list's width beside this column
    let beside: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else { return subview.sizeThatFits(proposal) }
        let widest = max(0, min(width, SharedStyle.Bubble.widest(in: width + beside)))
        let size = subview.sizeThatFits(ProposedViewSize(width: widest, height: proposal.height))
        return CGSize(width: max(widest, size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        guard let subview = subviews.first else { return }
        let proposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        if isOwn {
            subview.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: proposal)
        } else {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: proposal)
        }
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void
    ) -> CGFloat? {
        guard guide == .bubbleFoot, let subview = subviews.first else { return nil }
        return subview.dimensions(in: ProposedViewSize(width: bounds.width, height: bounds.height))[explicit: guide].map { bounds.minY + $0 }
    }
}

// MARK: - Worked out once per row

/// A bubble's row and what its body reads off it more than once or at a cost, worked out once per configuration
/// of the cell, not at every body (a reply swipe draws the row again at every frame): sticker or not, the reaction
/// kinds, the words with the mentions marked and in their styled pieces, where their last line ends, the forward's date in
/// words.
@MainActor
@propertyWrapper
struct ChatBubbleRow {
    struct Derived {
        let isSticker: Bool
        let reactionKinds: [ChatReactionKind]
        let bodyText: AttributedString
        /// the XEP-0393 tree in pieces (`MessageStyling`), nil where the row has none
        let styledBody: [StyledPiece]?
        /// some of the words are a spoiler's, not shown until tapped
        let isVeiled: Bool
        let forwardWhen: String?
        let lastLine = ChatLastLine()

        /// the words with their spoilers shown
        var unveiled: (plain: AttributedString, styled: [StyledPiece]?) {
            (BodyLinks.unveiled(bodyText), styledBody?.map(\.unveiled))
        }
    }

    let wrappedValue: ChatMessageContainerItem
    let projectedValue: Derived

    init(wrappedValue: ChatMessageContainerItem) {
        self.wrappedValue = wrappedValue
        let message = wrappedValue.message
        // our own bubble is the accent in the dark: a mention on it in the bubble's words' colour
        let mentionTint = message.isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active
        let words = message.isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
        let ink = StyledInk(marker: words.opacity(0.55), mention: mentionTint, underlinesLinks: message.isOutgoing, veil: words.opacity(0.3))
        let mentions = message.mentions + wrappedValue.config.nickMentions
        // a search hit's words are marked on its plain text, as the styled pieces carry no ranges
        let matches = wrappedValue.config.searchMatches
        let plain = BodyLinks.plain(message.body, mentions: mentions, spans: message.spans, ink: ink)
        projectedValue = Derived(
            isSticker: !message.retracted && message.attachments.contains(where: \.isSticker),
            reactionKinds: message.retracted ? [] : ChatReactionKind.kinds(message.reactions),
            bodyText: matches.isEmpty ? plain : BodyLinks.marked(plain, body: message.body, ranges: matches),
            styledBody: matches.isEmpty ? MessageStyling.blocks(of: message).map { blocks in
                MessageStyling.pieces(
                    blocks,
                    mentions: MessageStyling.mentionWords(message.body, mentions: mentions),
                    spans: StyledSpans(message.spans, in: message.body),
                    ink: ink,
                    lead: message.raw["me"].boolValue ? "/me " : ""
                )
            } : nil,
            isVeiled: BodyLinks.isVeiled(plain),
            forwardWhen: message.isForward && message.forwardDate > 0
                ? Date(timeIntervalSince1970: TimeInterval(message.forwardDate)).formatted(date: .abbreviated, time: .shortened)
                : nil
        )
    }
}
