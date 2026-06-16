import SwiftfulRouting
import SwiftUI
import CoreImage.CIFilterBuiltins
import QuartzCore

protocol SharedTabBarItem: Hashable, CaseIterable {
    var icon: String { get }
    var title: String { get }
    var badge: AnyView? { get }
}

struct SharedTabBar<Item: SharedTabBarItem, TabViews: View>: View {
    @Binding var selectedTab: Item
    let tabViews: TabViews

    init(
        selectedTab: Binding<Item>,
        @ViewBuilder tabViews: () -> TabViews
    ) {
        self._selectedTab = selectedTab
        self.tabViews = tabViews()
    }

    var body: some View {
        UnionTabView(
            selection: $selectedTab,
            tabs: Array(Item.allCases)
        ) {
            tabViews
        } item: { tab in
            SharedTabBarButton(
                item: tab,
                selectedTab: $selectedTab
            )
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private struct SharedTabBarButton<Item: SharedTabBarItem>: View {
    let item: Item
    @Binding var selectedTab: Item

    var body: some View {
        Button {
            selectedTab = item
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .foregroundStyle(selectedTab == item ? Color.Material.Elements.active : .Material.Elements.inactive)
                    .font(.system(size: 24, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .overlay(alignment: .topTrailing) {
                        item.badge?
                            .offset(x: 4, y: -4)
                    }

                Text(item.title)
                    .font(.sub1)
                    .foregroundStyle(selectedTab == item ? Color.Material.Text.main : .Material.Elements.inactive)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if item == selectedTab {
                    if #available(iOS 26, *) {
                        Capsule()
                            .fill(Color.Material.Background.light)
                    } else {
                        Capsule()
                            .fill(Color.Material.Background.light)
                            .lightShadow()
                    }
                }
            }
            .padding(4)
            .sensoryFeedback(.selection, trigger: selectedTab)
        }
    }
}
