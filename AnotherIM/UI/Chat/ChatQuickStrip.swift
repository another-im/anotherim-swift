import SwiftUI

extension VerticalAlignment {
    private enum BubbleFoot: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.bottom] }
    }

    /// The bubble's own bottom where something stands under it, else the bottom.
    static let bubbleFoot = VerticalAlignment(BubbleFoot.self)
}

/// A bubble and the buttons under it: they are as wide as the bubble, and not narrower than `Bubble.keysWidth` or their
/// longest label while the column has the room. The bubble alone is laid out as it was.
struct ChatQuickColumn: Layout {
    private let gap = SharedStyle.Space.x4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        guard let bubble = subviews.first?.sizeThatFits(proposal) else { return .zero }
        guard subviews.count > 1 else { return bubble }
        let strip = strip(under: bubble, proposal, subviews)
        return CGSize(width: max(bubble.width, strip.width), height: bubble.height + gap + strip.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
        guard subviews.count > 1, let bubble = subviews.first?.sizeThatFits(proposal) else { return }
        let strip = strip(under: bubble, proposal, subviews)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + bubble.height + gap), proposal: ProposedViewSize(strip))
    }

    /// the sender's picture stays at the bubble's foot
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void
    ) -> CGFloat? {
        guard guide == .bubbleFoot, subviews.count > 1, let bubble = subviews.first?.sizeThatFits(proposal) else { return nil }
        return bounds.minY + bubble.height
    }

    private func strip(under bubble: CGSize, _ proposal: ProposedViewSize, _ subviews: Subviews) -> CGSize {
        let longest = subviews[1].sizeThatFits(.unspecified).width
        let width = min(max(bubble.width, SharedStyle.Bubble.keysWidth, longest), proposal.width ?? .infinity)
        return CGSize(width: width, height: subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }
}

/// Buttons in the order sent, as many to a line as fit, a line filling the width: in equal parts where the longest label
/// there fits one, else each its own width and an equal share of what is left. With no width given, as wide as the longest.
struct ChatQuickKeys: Layout {
    private let gap = SharedStyle.Space.x6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        guard let width = proposal.width, width.isFinite else { return CGSize(width: sizes.map(\.width).max() ?? 0, height: height) }
        let count = CGFloat(lines(within: width, sizes.map(\.width)).count)
        return CGSize(width: width, height: height * count + gap * max(count - 1, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        var top = bounds.minY
        for line in lines(within: bounds.width, sizes.map(\.width)) {
            let room = bounds.width - gap * CGFloat(line.count - 1)
            let part = room / CGFloat(line.count)
            let isEven = line.allSatisfy { sizes[$0].width <= part }
            let spare = (room - line.reduce(0) { $0 + sizes[$1].width }) / CGFloat(line.count)
            var left = bounds.minX
            for index in line {
                let width = isEven || line.count == 1 ? part : sizes[index].width + spare
                subviews[index].place(at: CGPoint(x: left, y: top), proposal: ProposedViewSize(width: width, height: height))
                left += width + gap
            }
            top += height + gap
        }
    }

    private func lines(within width: CGFloat, _ widths: [CGFloat]) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var taken = CGFloat.zero
        for index in widths.indices {
            // the bounds come back rounded to the screen's pixels
            if index > start, taken + gap + widths[index] > width + 0.5 {
                lines.append(start ..< index)
                start = index
            }
            taken = index == start ? widths[index] : taken + gap + widths[index]
        }
        if start < widths.count { lines.append(start ..< widths.count) }
        return lines
    }
}

/// The buttons that belong to a message (XEP-0439), under its bubble; a label longer than a line is cut.
struct ChatQuickStrip: View {
    let message: TackyMessage
    let isRoom: Bool
    let mark: ChatQuickMark
    let onAction: (TackyTypes.QuickAction) -> Void
    let onResponse: (TackyTypes.QuickResponse) -> Void

    var body: some View {
        let actions = ChatQuickResponses.actions(of: message, isRoom: isRoom)
        let responses = ChatQuickResponses.responses(of: message, isRoom: isRoom)
        let chosen = actions.first { $0.id == mark.chosen }
        VStack(alignment: .leading, spacing: SharedStyle.Space.x6) {
            if let chosen { choice(chosen.label) }
            if chosen == nil || !responses.isEmpty {
                ChatQuickKeys {
                    if chosen == nil {
                        ForEach(actions.indices, id: \.self) { index in
                            action(actions[index])
                        }
                    }
                    ForEach(responses.indices, id: \.self) { index in
                        response(responses[index])
                    }
                }
            }
        }
    }

    private func action(_ action: TackyTypes.QuickAction) -> some View {
        let isWaiting = mark.waiting == action.id
        return Button {
            onAction(action)
        } label: {
            // the button keeps its width while it waits
            Text(action.label)
                .opacity(isWaiting ? 0 : 1)
                .overlay {
                    if isWaiting { ProgressView().controlSize(.small) }
                }
        }
        .buttonStyle(.kitKey)
        .help(action.label)
        .accessibilityLabel(action.label)
        .accessibilityIdentifier("chat.message.action")
    }

    private func response(_ response: TackyTypes.QuickResponse) -> some View {
        let value = ChatQuickResponses.shownValue(response)
        return Button {
            onResponse(response)
        } label: {
            HStack(spacing: SharedStyle.Space.x4) {
                Text(response.label)
                if !value.isEmpty {
                    Text(value)
                        .fontWeight(.regular)
                }
            }
        }
        .buttonStyle(.kitKey)
        .disabled(!mark.isLive)
        .help(response.value)
        .accessibilityIdentifier("chat.message.response")
    }

    /// the button pressed, in place of them all
    private func choice(_ label: String) -> some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: "checkmark")
                .accessibilityHidden(true)
            Text(label)
                .lineLimit(1)
        }
        .font(SharedStyle.Fonts.body)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .modifier(KitKeyFace(fill: SharedStyle.Colors.Elements.inactive.opacity(0.08)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isSelected)
        .accessibilityIdentifier("chat.message.chosen")
    }
}
