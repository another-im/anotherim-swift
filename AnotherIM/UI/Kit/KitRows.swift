import SwiftUI

/// A settings row's tile: a contour SF Symbol in its colour at 75 % on a square of the same colour at 10 %,
/// sized with the text (style guide, settings icons).
struct KitIconTile: View {
    let systemImage: String
    var tint: Color = Color(.systemBlue)

    var body: some View {
        let side = SharedStyle.Fonts.element(SharedStyle.Size.tile)
        Image(systemName: systemImage)
            .font(.system(size: side * 0.56, weight: .medium))
            .foregroundStyle(tint.opacity(0.75))
            .frame(width: side, height: side)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: side * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A list or form row: an optional leading view (a tile, an avatar), a title, a line under it, a value at the
/// trailing edge, and the chevron when it opens a page. The words wrap rather than clip at large sizes.
struct KitRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var value: String?
    var titleColor: Color = SharedStyle.Colors.Text.main
    var showsChevron = false
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            leading()
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(title)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(titleColor)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let value, !value.isEmpty {
                Text(value)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
            }
            trailing()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension KitRow where Leading == EmptyView, Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, value: String? = nil, titleColor: Color = SharedStyle.Colors.Text.main, showsChevron: Bool = false) {
        self.init(title: title, subtitle: subtitle, value: value, titleColor: titleColor, showsChevron: showsChevron, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

extension KitRow where Leading == KitIconTile, Trailing == EmptyView {
    init(_ title: String, systemImage: String, tint: Color, subtitle: String? = nil, value: String? = nil, showsChevron: Bool = false) {
        self.init(
            title: title, subtitle: subtitle, value: value, showsChevron: showsChevron,
            leading: { KitIconTile(systemImage: systemImage, tint: tint) },
            trailing: { EmptyView() }
        )
    }
}

/// A row that opens a page, pushed on the screen's stack: the whole row pressed.
struct KitNavigationRow<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
        }
        .buttonStyle(KitRowButtonStyle())
        .accessibilityAddTraits(.isButton)
    }
}

/// A row pressed: its ground darkens under the finger, as a list's own row does; never dims its words.
struct KitRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .background(configuration.isPressed ? Color(.systemFill) : Color.clear)
    }
}

/// A switch in a row: the system's toggle, its own colour (hig; style guide 5а).
struct KitToggleRow: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var tint: Color = Color(.systemBlue)
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: SharedStyle.Space.x12) {
                if let systemImage {
                    KitIconTile(systemImage: systemImage, tint: tint)
                }
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(title)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
        }
    }
}

/// A form's section with a title over it and a note under it in the guide's two names (style guide 1а).
struct KitSection<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        Section {
            content()
        } header: {
            if let title, !title.isEmpty {
                Text(title)
                    .font(SharedStyle.Fonts.sectionTitle)
                    .textCase(.uppercase)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        } footer: {
            if let note, !note.isEmpty {
                Text(note)
                    .font(SharedStyle.Fonts.sectionNote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }
}

/// The rule between a list's rows, from where the words start to the trailing edge (style guide 4в10).
struct KitRowSeparator: View {
    var leadingInset: CGFloat = 0
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(height: SharedStyle.Size.hairline / displayScale)
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

/// A row picked among many (who to forward to, whom to invite): the picture, the name and a line under it, the
/// round tick at the trailing edge filled with the accent once picked; the whole row pressed.
struct KitPickRow<Picture: View, Line: View>: View {
    let title: String
    let isPicked: Bool
    let onTap: () -> Void
    @ViewBuilder var picture: () -> Picture
    @ViewBuilder var line: () -> Line

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: SharedStyle.Space.x12) {
                picture()
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(title)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    line()
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                KitPickMark(isPicked: isPicked)
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x6)
            .frame(minHeight: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

/// The round tick of a picked row, as the chat's selection draws it.
struct KitPickMark: View {
    let isPicked: Bool

    var body: some View {
        let side = SharedStyle.Fonts.element(SharedStyle.Space.x24)
        Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
            .resizable()
            .foregroundStyle(isPicked ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
