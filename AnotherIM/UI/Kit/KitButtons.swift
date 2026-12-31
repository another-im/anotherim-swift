import SwiftUI

/// A wide button: `primary` filled with the accent under white words, `secondary` the accent's words on its
/// pale wash, `destructive` red words on a red wash. Its height grows with the text, never clips.
struct KitButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    var kind: Kind = .primary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SharedStyle.Fonts.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(fill, in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : (isEnabled ? 1 : SharedStyle.Dim.muted))
            .contentShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous))
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary: SharedStyle.Colors.Elements.active
        case .destructive: SharedStyle.Colors.Status.red
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: SharedStyle.Colors.Elements.activeFill
        case .secondary: SharedStyle.Colors.Elements.active.opacity(0.12)
        case .destructive: SharedStyle.Colors.Status.red.opacity(0.12)
        }
    }
}

extension ButtonStyle where Self == KitButtonStyle {
    static var kitPrimary: KitButtonStyle { KitButtonStyle(kind: .primary) }
    static var kitSecondary: KitButtonStyle { KitButtonStyle(kind: .secondary) }
    static var kitDestructive: KitButtonStyle { KitButtonStyle(kind: .destructive) }
}

/// A small button inside a row or a strip, its words on a capsule: `primary` white on the accent, `secondary` the
/// accent's words on its pale wash, `destructive` red words on a red wash.
struct KitChipButtonStyle: ButtonStyle {
    var kind: KitButtonStyle.Kind = .primary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(SharedStyle.Label.chip)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : (isEnabled ? 1 : SharedStyle.Dim.muted))
            // a finger's height, past the capsule's
            .contentShape(Rectangle().scale(x: 1, y: 1.4))
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary: SharedStyle.Colors.Elements.active
        case .destructive: SharedStyle.Colors.Status.red
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: SharedStyle.Colors.Elements.activeFill
        case .secondary: SharedStyle.Colors.Elements.active.opacity(0.12)
        case .destructive: SharedStyle.Colors.Status.red.opacity(0.12)
        }
    }
}

extension ButtonStyle where Self == KitChipButtonStyle {
    static var kitChip: KitChipButtonStyle { KitChipButtonStyle(kind: .primary) }
    static var kitChipSecondary: KitChipButtonStyle { KitChipButtonStyle(kind: .secondary) }
    static var kitChipDestructive: KitChipButtonStyle { KitChipButtonStyle(kind: .destructive) }
}

/// A key under a message, one of a few sharing a line: white words on the accent; one that cannot be pressed is the
/// accent's words on its pale wash inside a line of it.
struct KitKeyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let accent = SharedStyle.Colors.Elements.active
        let ink = isEnabled ? Color.white : accent
        configuration.label
            .font(SharedStyle.Fonts.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(ink)
            .tint(ink)
            .frame(maxWidth: .infinity)
            .modifier(KitKeyFace(
                fill: isEnabled ? SharedStyle.Colors.Elements.activeFill : accent.opacity(0.2),
                line: isEnabled ? .clear : accent.opacity(0.5)
            ))
            .opacity(configuration.isPressed ? 0.7 : (isEnabled ? 1 : SharedStyle.Dim.muted))
    }
}

extension ButtonStyle where Self == KitKeyButtonStyle {
    static var kitKey: KitKeyButtonStyle { KitKeyButtonStyle() }
}

/// A key's shape and height, on one that is not pressed too.
struct KitKeyFace: ViewModifier {
    let fill: Color
    var line = Color.clear

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous)
        content
            .padding(.horizontal, SharedStyle.Space.x12)
            .padding(.vertical, SharedStyle.Space.x8)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(line, lineWidth: 1))
            .contentShape(shape)
    }
}

/// A round button floating over a list: to the latest message, to a mention. A count rides its top.
struct KitFloatingButton: View {
    let systemImage: String
    let label: String
    var badge: UInt64 = 0
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var side = SharedStyle.Size.floatingButton

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(width: side, height: side)
                .kitGlass(in: Circle())
                .overlay(alignment: .top) {
                    if badge > 0 {
                        KitCountBadge(count: badge)
                            .offset(y: -SharedStyle.Size.badge / 2)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(badge > 0 ? String(badge) : "")
    }
}

/// A round action under a page's picture: Message, Call, Video, Mute; the glyph over its word.
struct KitActionButton: View {
    let systemImage: String
    let title: String
    var tint: Color = SharedStyle.Colors.Elements.active
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KitActionFace(systemImage: systemImage, title: title, tint: tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

extension View {
    /// Glass on iOS 26, the thin material before it: a floating button, the own menu, a pill over a list.
    @ViewBuilder
    func kitGlass(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(SharedStyle.Colors.Shape.separator.opacity(0.5), lineWidth: 0.5))
        }
    }
}
