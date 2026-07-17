import SwiftUI

protocol SharedTabBarItem: CaseIterable, Hashable {
    var icon: String { get }
    var title: String { get }
}

struct SharedTabBar<Item: SharedTabBarItem, TabViews: View>: View {
    @Binding var selectedTab: Item
    private let badgeCount: (Item) -> UInt64
    private let tabViews: TabViews

    init(
        selectedTab: Binding<Item>,
        badgeCount: @escaping (Item) -> UInt64 = { _ in 0 },
        @ViewBuilder tabViews: () -> TabViews
    ) {
        _selectedTab = selectedTab
        self.badgeCount = badgeCount
        self.tabViews = tabViews()
    }

    var body: some View {
        UnionTabView(selection: $selectedTab, tabs: Array(Item.allCases)) {
            tabViews
        } item: { tab in
            SharedTabBarButton(
                item: tab,
                badgeCount: badgeCount(tab),
                selectedTab: $selectedTab
            )
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

struct SharedUnreadBadge: View {
    let count: UInt64

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.Material.Elements.active, in: Capsule())
            .accessibilityLabel(String(count))
    }

    private var text: String {
        count > 99 ? "99+" : String(count)
    }
}

private struct SharedTabBarButton<Item: SharedTabBarItem>: View {
    let item: Item
    let badgeCount: UInt64
    @Binding var selectedTab: Item

    var body: some View {
        Button {
            selectedTab = item
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(selectedTab == item ? Color.Material.Elements.active : Color.Material.Elements.inactive)
                    .symbolRenderingMode(.hierarchical)
                    .overlay(alignment: .topTrailing) {
                        if badgeCount > 0 {
                            SharedUnreadBadge(count: badgeCount)
                                .offset(x: 8, y: -6)
                        }
                    }

                Text(item.title)
                    .font(.sub1)
                    .foregroundStyle(selectedTab == item ? Color.Material.Text.main : Color.Material.Elements.inactive)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if selectedTab == item {
                    Capsule()
                        .fill(Color.Material.Background.light)
                        .lightShadow()
                }
            }
            .padding(4)
            .sensoryFeedback(.selection, trigger: selectedTab)
        }
        .buttonStyle(.plain)
    }
}
