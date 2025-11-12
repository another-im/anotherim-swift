import SwiftfulRouting
import SwiftUI

protocol TabBarItem: Hashable, CaseIterable {
    var icon: String { get }
    var title: String { get }

    associatedtype Badge: View
    @ViewBuilder
    func badge() -> Badge
}

struct TabBar<Item: TabBarItem>: View {
    @Binding var selectedTab: Item

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 0) {
                ForEach(Array(Item.allCases), id: \.self) { tab in
                    TabBarButton(item: tab, selectedTab: $selectedTab)
                }
            }
        }
        .frame(height: UIConstants.tabBarHeight)
        .background(.ultraThinMaterial)
    }
}

private struct TabBarButton<Item: TabBarItem>: View {
    let item: Item
    @Binding var selectedTab: Item

    var body: some View {
        Button(
            action: {
                selectedTab = item
            },
            label: {
                VStack(spacing: 2) {
                    Image(systemName: item.icon)
                        .foregroundStyle(item == selectedTab ? Color.Material.Elements.active : .Material.Elements.inactive)
                        .font(.system(size: 24, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .overlay(alignment: .topTrailing) {
                            item.badge()
                                .offset(x: 4, y: -4)
                        }

                    Text(item.title)
                        .font(.sub1)
                        .foregroundStyle(item == selectedTab ? Color.Material.Text.main : .Material.Elements.inactive)

                    Spacer()
                }
                .padding(.top, 5)
                .frame(maxWidth: .infinity)
            }
        )
        .sensoryFeedback(.selection, trigger: selectedTab)
    }
}
