import SwiftUI

/// A section's heading with a mark before its words and a count after them in the accent (a group's members by
/// rank, the banned, the voice requests): small capitals, one line, read as a header.
struct KitSectionHeader: View {
    let title: String
    var systemImage: String?
    var count: Int?

    var body: some View {
        HStack(spacing: SharedStyle.Space.x6) {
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
        .font(SharedStyle.Fonts.sectionTitle)
        .textCase(.uppercase)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A row whose value is picked from the system's menu, its tile given: the title, the value at the trailing edge
/// with the up-down chevron (a group's notifications, an account to act from).
struct KitPickerRow<Value: Hashable, Leading: View, Options: View>: View {
    let title: String
    let value: String
    @Binding var selection: Value
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var options: () -> Options

    var body: some View {
        Menu {
            Picker(title, selection: $selection, content: options)
                .pickerStyle(.inline)
        } label: {
            KitRow(title: title, value: value, sharesWidth: true, leading: leading) {
                Image(systemName: "chevron.up.chevron.down")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(value)
    }
}
