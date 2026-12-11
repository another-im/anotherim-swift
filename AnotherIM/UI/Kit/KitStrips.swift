import SwiftUI

/// A strip under a screen's bar, in the bar's `strip` slot: a pinned message, a contact request, a call going
/// on, an encryption notice, search in the chat. The bar's ground runs under it; a rule parts it from the bar.
struct KitStrip<Content: View>: View {
    var action: (() -> Void)?
    @ViewBuilder var content: () -> Content

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(SharedStyle.Colors.Shape.separator)
                .frame(height: SharedStyle.Size.hairline / displayScale)
            Group {
                if let action {
                    Button(action: action) { row }
                        .buttonStyle(KitRowButtonStyle())
                } else {
                    row
                }
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var row: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            content()
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x6)
        .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A strip's words: an accent title over a line, as the pins bar and a reply's quote have them, the accent bar
/// at their leading edge.
struct KitStripQuote: View {
    let title: String
    let text: String
    var tint: Color = SharedStyle.Colors.Elements.active

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            RoundedRectangle(cornerRadius: 1)
                .fill(tint)
                .frame(width: 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Two answers halving a strip's width: Decline, a thin rule, Accept in bold (style guide 4в26).
struct KitStripAnswers: View {
    let declineTitle: String
    let acceptTitle: String
    let onDecline: () -> Void
    let onAccept: () -> Void

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onDecline) {
                Text(declineTitle)
                    .font(SharedStyle.Fonts.body)
                    .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
            Rectangle()
                .fill(SharedStyle.Colors.Shape.separator)
                .frame(width: SharedStyle.Size.hairline / displayScale)
                .padding(.vertical, SharedStyle.Space.x8)
            Button(action: onAccept) {
                Text(acceptTitle)
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(.plain)
        .foregroundStyle(SharedStyle.Colors.Elements.active)
    }
}
