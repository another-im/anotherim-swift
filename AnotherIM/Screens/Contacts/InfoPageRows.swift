import SwiftUI

// The rows the info pages share -- a contact's, a group's, the members
// page and a member's card -- so the pages read as one (the user,
// 2026-11-17: the members window's "fonts are different, style is
// different, text misaligned"). After anotherim-js muc-details.ts and
// form-styles.ts: a row's words at the body size, its second line and
// captions small and dim; a glyph in the column a member's picture takes,
// so a row's title lines up with the names; a section's heading in small
// capitals with its count in the accent. Every font is the type scale's
// (`SharedStyle.Fonts`), never a platform default: the Mac draws a Form's
// own headers, switches' labels and pickers in its own faces.

/// The info pages' measure.
enum InfoPage {
    /// The column a row's glyph stands in: a member's picture's width, so
    /// a glyph row's title and a member's name start at one line.
    static var glyphColumn: CGFloat {
        SharedListRowIconSize.small.size
    }
}

/// A section's heading (muc-details.ts `.group`): its mark, the words in
/// small capitals, the count in the accent; the Form's own, not the
/// platform's, whose Mac face is a title's.
struct InfoSectionHeader: View {
    let title: String
    var systemImage: String?
    var count: Int?

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(title)
            if let count {
                Text(count, format: .number)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
        .font(SharedStyle.Fonts.caption)
        .fontWeight(.semibold)
        .tracking(0.5)
        .textCase(.uppercase)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A row's glyph, centred in the pictures' column.
struct InfoRowGlyph: View {
    let systemImage: String
    var tint = SharedStyle.Colors.Text.sub

    var body: some View {
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.glyph)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .frame(width: InfoPage.glyphColumn)
            .accessibilityHidden(true)
    }
}

/// The chevron of a row that opens a page: quiet, but seen.
struct InfoChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(SharedStyle.Fonts.caption)
            .fontWeight(.semibold)
            .foregroundStyle(SharedStyle.Colors.Text.sub.opacity(0.7))
            .accessibilityHidden(true)
    }
}

/// A row that opens a page or does a thing (muc-details.ts `.row-button`):
/// its glyph, a title over a dim line, the chevron where a page opens.
struct InfoLinkRow: View {
    let systemImage: String
    var tint = SharedStyle.Colors.Text.sub
    let title: String
    var titleColor = SharedStyle.Colors.Text.main
    var subtitle: String?
    var showsChevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SharedStyle.Spacing.default) {
                InfoRowGlyph(systemImage: systemImage, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(titleColor)
                    if let subtitle {
                        Text(subtitle)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsChevron {
                    InfoChevron()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension InfoLinkRow {
    /// Leave, delete, block, report: the row in red, no chevron.
    static func destructive(_ title: String, systemImage: String, action: @escaping () -> Void) -> InfoLinkRow {
        InfoLinkRow(
            systemImage: systemImage,
            tint: SharedStyle.Colors.Status.red,
            title: title,
            titleColor: SharedStyle.Colors.Status.red,
            showsChevron: false,
            action: action
        )
    }

    /// A verb in the accent (Invite…, Unblock), no chevron.
    static func accent(_ title: String, systemImage: String, action: @escaping () -> Void) -> InfoLinkRow {
        InfoLinkRow(
            systemImage: systemImage,
            tint: SharedStyle.Colors.Elements.active,
            title: title,
            titleColor: SharedStyle.Colors.Elements.active,
            showsChevron: false,
            action: action
        )
    }
}

/// A switch with its words (muc-details.ts `.autojoin`): the title over a
/// dim line, the switch at the end. The words are drawn here, not as the
/// switch's label, which the Mac draws in its own faces and sizes.
struct InfoToggleRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                if let subtitle {
                    Text(subtitle)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(SharedStyle.Colors.Elements.active)
                .accessibilityHint(subtitle ?? "")
        }
    }
}

/// A choice of a few (Notifications): the title, and the choice made in
/// a menu at the end, in the page's faces rather than a picker's.
struct InfoMenuRow<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            Text(title)
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.value) { option in
                        Text(option.title).tag(option.value)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Text(options.first { $0.value == selection }?.title ?? "")
                        .font(SharedStyle.Fonts.subheadline)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(SharedStyle.Fonts.caption)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(title)
        }
    }
}
