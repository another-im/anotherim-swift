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
            .background(SharedStyle.Colors.Elements.active, in: Capsule())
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

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            selectedTab = item
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(selectedTab == item ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
                    .symbolRenderingMode(.hierarchical)
                    .overlay(alignment: .topTrailing) {
                        if badgeCount > 0 {
                            SharedUnreadBadge(count: badgeCount)
                                .offset(x: 8, y: -6)
                        }
                    }

                Text(item.title)
                    .font(SharedStyle.Fonts.sub1)
                    .lineLimit(1)
                    // Shrinks for a long title in a narrow item, never for
                    // the item's height.
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(selectedTab == item ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Elements.inactive)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Capsule()
                    .fill(buttonBaseColor)
                    .overlay {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(topHighlightOpacity),
                                        Color.white.opacity(0.03)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                Color.white.opacity(selectedTab == item ? 0.34 : 0.16),
                                lineWidth: 0.75
                            )
                    }
                    .shadow(
                        color: Color.black.opacity(selectedTab == item ? 0.10 : 0.04),
                        radius: selectedTab == item ? 5 : 2,
                        x: 0,
                        y: selectedTab == item ? 2 : 1
                    )
            }
            .padding(4)
            .sensoryFeedback(.selection, trigger: selectedTab)
        }
        .buttonStyle(.plain)
    }

    private var buttonBaseColor: Color {
        if selectedTab == item {
            return colorScheme == .dark
                ? Color.white.opacity(0.10)
                : Color.white.opacity(0.42)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.035)
            : Color.white.opacity(0.16)
    }

    private var topHighlightOpacity: Double {
        if selectedTab == item {
            return colorScheme == .dark ? 0.16 : 0.72
        }
        return colorScheme == .dark ? 0.07 : 0.30
    }
}
