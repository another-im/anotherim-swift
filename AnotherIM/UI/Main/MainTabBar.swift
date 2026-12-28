import SwiftUI

extension View {
    /// The tab bar over the screens: a capsule at the foot of the window or of the wide one's list column, behind the
    /// keyboard when it is up. `room` hears how much of the safe area's foot it takes, for the screens' last lines to
    /// stand clear of it.
    func mainTabBar(_ bar: MainTabBar, room: Binding<CGFloat>) -> some View {
        overlay {
            GeometryReader { geometry in
                let safe = geometry.safeAreaInsets.bottom
                let gap = max(SharedStyle.Space.x20, safe - SharedStyle.Space.x12)
                bar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        room.wrappedValue = height + gap - safe + SharedStyle.Space.x8
                    }
                    .padding(.horizontal, SharedStyle.Space.x20)
                    .padding(.bottom, gap)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }
}

/// The tabs on a floating capsule: a filled icon in the accent on its wash marks the open one, the rest grey, the counts stand beside
/// their icons, red as the system's. It grows with the text up to the largest plain size; past it a held item shows large, as the system's
/// own bar does.
struct MainTabBar: View {
    let selectedTab: MainTab
    var badges: [MainTab: Int] = [:]
    /// the Chats tab's own menu on a hold, the Mac's right click
    var chatsMenu: () -> [KitMenuEntry] = { [] }
    let onSelect: (MainTab) -> Void

    @Namespace private var selection

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.bar, id: \.self) { tab in
                item(tab)
            }
        }
        .padding(SharedStyle.Space.x4)
        // the glass, even under a pale ground, lets the rows' words be read among the titles: it is left the rim,
        // and behind the tabs: round them it draws its edge over the counts that stand out past it
        .background {
            Capsule()
                .fill(SharedStyle.Colors.Background.light)
                .kitGlass(in: Capsule())
        }
        .animation(SharedStyle.Motion.bar, value: selectedTab)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        // read after the screen, as the system's
        .accessibilitySortPriority(-1)
        .accessibilityIdentifier("main.tabBar")
    }

    /// the tab with a menu shows it on a hold; the others, large words at the accessibility sizes
    @ViewBuilder private func item(_ tab: MainTab) -> some View {
        if tab == .chats {
            button(tab).kitHoldMenu(staysPut: true, chatsMenu)
        } else {
            button(tab)
                .accessibilityShowsLargeContentViewer {
                    Label(tab.title, systemImage: tab.icon)
                }
        }
    }

    private func button(_ tab: MainTab) -> some View {
        let isSelected = tab == selectedTab
        let badge = badges[tab] ?? 0
        return Button {
            onSelect(tab)
        } label: {
            MainItemFace(icon: Text(Image(systemName: tab.icon)), title: tab.title, badge: badge, badgeFill: SharedStyle.Colors.Status.red, isSelected: isSelected)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(SharedStyle.Colors.Elements.active.opacity(0.12))
                            .matchedGeometryEffect(id: "selection", in: selection)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityValue(badge > 0 ? String(localized: "ChatsList.folder.unreadCount", defaultValue: "\(badge) unread") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An icon over a name, its count beside the icon: a tab in the bar, a folder in the rail.
struct MainItemFace: View {
    let icon: Text
    let title: String
    let badge: Int
    var badgeFill = SharedStyle.Colors.Elements.activeFill
    /// the count on the icon's corner, where there is no room for it beside the icon
    var badgeOverlaps = false
    var titleLines = 1
    let isSelected: Bool

    @ScaledMetric(relativeTo: .title3) private var iconHeight = SharedStyle.Rail.iconHeight

    var body: some View {
        VStack(spacing: SharedStyle.Space.x2) {
            icon
                .symbolVariant(isSelected ? .fill : .none)
                .font(SharedStyle.Fonts.title3)
                .frame(height: SharedStyle.isMac ? SharedStyle.Fonts.element(SharedStyle.Rail.iconHeight) : iconHeight)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Color.clear
                            .frame(width: 0, height: 0)
                            .overlay(alignment: badgeOverlaps ? .center : .leading) {
                                KitCountBadge(count: UInt64(badge), fill: badgeFill)
                                    .fixedSize()
                            }
                            .offset(y: badgeOverlaps ? SharedStyle.Space.x4 : 0)
                    }
                }
            Text(title)
                .font(SharedStyle.Fonts.caption2.weight(isSelected ? .semibold : .regular))
                .lineLimit(titleLines)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(isSelected ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
        .padding(.vertical, SharedStyle.Rail.itemPadding)
        .frame(maxWidth: SharedStyle.Rail.width, minHeight: SharedStyle.Size.hitTarget)
    }
}
