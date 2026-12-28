import SwiftUI

/// The chat list's folders in a row that scrolls sideways: capsules, the open one filled with the accent, or, on the
/// phone (`isUnderlined`), words, the open one underlined. Tapped again the open one asks its list to go to the top
/// (style guide 4в2). Swiping the pages under them is the screen's.
struct KitTabs<ID: Hashable>: View {
    struct Tab: Identifiable {
        let id: ID
        let title: String
        var unread: UInt64 = 0
    }

    let tabs: [Tab]
    @Binding var selection: ID
    var isUnderlined = false
    var onReselect: (ID) -> Void = { _ in }
    /// a tab's own menu on a hold, the Mac's right click
    var menu: ((ID) -> [KitMenuEntry])?

    @Namespace private var underline

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: isUnderlined ? SharedStyle.Space.x24 : SharedStyle.Space.x8) {
                    ForEach(tabs) { tab in
                        button(tab)
                            .id(tab.id)
                    }
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.vertical, isUnderlined ? 0 : SharedStyle.Space.x6)
                .animation(isUnderlined ? SharedStyle.Motion.bar : nil, value: selection)
            }
            .wheelScrollsSideways()
            .onChange(of: selection) { _, id in
                withAnimation(SharedStyle.Motion.bar) { reader.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func button(_ tab: Tab) -> some View {
        if let menu {
            face(tab).kitHoldMenu { menu(tab.id) }
        } else {
            face(tab)
        }
    }

    private func face(_ tab: Tab) -> some View {
        let isSelected = tab.id == selection
        return Button {
            if isSelected {
                onReselect(tab.id)
            } else {
                selection = tab.id
            }
        } label: {
            if isUnderlined {
                word(tab, isSelected: isSelected)
            } else {
                capsule(tab, isSelected: isSelected)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab.unread > 0 ? String(tab.unread) : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func word(_ tab: Tab, isSelected: Bool) -> some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Text(tab.title)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                .lineLimit(1)
            if tab.unread > 0 {
                KitCountBadge(count: tab.unread)
            }
        }
        .frame(minHeight: SharedStyle.Size.hitTarget)
        .overlay(alignment: .bottom) {
            if isSelected {
                KitUnderline()
                    // out past the word: a count's round end leaves air on its side, the word's first letter none
                    .padding(.horizontal, -SharedStyle.Space.x8)
                    .matchedGeometryEffect(id: "underline", in: underline)
            }
        }
        .contentShape(Rectangle())
    }

    private func capsule(_ tab: Tab, isSelected: Bool) -> some View {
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
}

/// The line under the open one of underlined sections.
private struct KitUnderline: View {
    var body: some View {
        Capsule()
            .fill(SharedStyle.Colors.Elements.active)
            .frame(height: 3)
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
                                KitUnderline()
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

/// Sections as pictures in a row that scrolls sideways: an emoji group, a sticker pack, the clock for the recent.
/// The open one stands on the accent's wash; the others are muted until open.
struct KitPictureTabs<ID: Hashable, Picture: View>: View {
    let tabs: [KitPictureTab<ID>]
    /// nil while none is open (a search shows)
    let selection: ID?
    let onSelect: (ID) -> Void
    @ViewBuilder var picture: (ID) -> Picture
    var menu: ((ID) -> [KitMenuEntry])?

    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 28

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SharedStyle.Space.x4) {
                    ForEach(tabs) { tab in
                        button(tab)
                            .id(tab.id)
                    }
                }
                .padding(.horizontal, SharedStyle.Space.x12)
                .padding(.vertical, SharedStyle.Space.x4)
            }
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(SharedStyle.Motion.bar) { reader.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func button(_ tab: KitPictureTab<ID>) -> some View {
        let isSelected = tab.id == selection
        let face = Button { onSelect(tab.id) } label: {
            picture(tab.id)
                .frame(width: side, height: side)
                .grayscale(isSelected ? 0 : 1)
                .opacity(isSelected ? 1 : 0.6)
                .padding(SharedStyle.Space.x8)
                .background {
                    if isSelected { Circle().fill(SharedStyle.Colors.Elements.active.opacity(0.14)) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tab.label)
        .accessibilityLabel(tab.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        if let menu {
            face.kitHoldMenu { menu(tab.id) }
        } else {
            face
        }
    }
}

/// One of the picture tabs: its id and the words VoiceOver and the pointer's tip say.
struct KitPictureTab<ID: Hashable>: Identifiable {
    let id: ID
    let label: String
}
