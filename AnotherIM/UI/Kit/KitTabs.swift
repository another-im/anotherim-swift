import SwiftUI

/// Sections as capsules in a row that scrolls sideways: the chat list's folders, a card's Media / Files /
/// Links, later a workspace's All / Unread / Groups. The open one is filled with the accent; tapped again it
/// asks its list to go to the top (style guide 4в2). Swiping the pages under them is the screen's.
struct KitTabs<ID: Hashable>: View {
    struct Tab: Identifiable {
        let id: ID
        let title: String
        var unread: UInt64 = 0
    }

    let tabs: [Tab]
    @Binding var selection: ID
    var onReselect: (ID) -> Void = { _ in }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SharedStyle.Space.x8) {
                    ForEach(tabs) { tab in
                        capsule(tab)
                            .id(tab.id)
                    }
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.vertical, SharedStyle.Space.x6)
            }
            .onChange(of: selection) { _, id in
                withAnimation(SharedStyle.Motion.bar) { reader.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func capsule(_ tab: Tab) -> some View {
        let isSelected = tab.id == selection
        return Button {
            if isSelected {
                onReselect(tab.id)
            } else {
                selection = tab.id
            }
        } label: {
            HStack(spacing: SharedStyle.Space.x6) {
                Text(tab.title)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .lineLimit(1)
                if tab.unread > 0 {
                    Text(tab.unread > 999 ? "999+" : String(tab.unread))
                        .font(SharedStyle.Fonts.badge)
                        .monospacedDigit()
                        .padding(SharedStyle.Label.badge)
                        .background(isSelected ? Color.white.opacity(0.25) : SharedStyle.Colors.Elements.activeFill, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .foregroundStyle(isSelected ? .white : SharedStyle.Colors.Text.main)
            .padding(SharedStyle.Label.chip)
            .background(isSelected ? AnyShapeStyle(SharedStyle.Colors.Elements.activeFill) : AnyShapeStyle(.fill.tertiary), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab.unread > 0 ? String(tab.unread) : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An underlined segment row for a few fixed sections in a card: Media, Files, Voice, Links.
struct KitSegments<ID: Hashable>: View {
    let items: [(id: ID, title: String)]
    @Binding var selection: ID

    @Namespace private var underline

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.id) { item in
                let isSelected = item.id == selection
                Button {
                    withAnimation(SharedStyle.Motion.bar) { selection = item.id }
                } label: {
                    Text(item.title)
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                        .overlay(alignment: .bottom) {
                            if isSelected {
                                Capsule()
                                    .fill(SharedStyle.Colors.Elements.active)
                                    .frame(height: 3)
                                    .matchedGeometryEffect(id: "underline", in: underline)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
