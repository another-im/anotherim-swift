import SwiftfulRouting
import SwiftUI
import CoreImage.CIFilterBuiltins
import QuartzCore

protocol SharedTabBarItem: Hashable, CaseIterable {
    var icon: String { get }
    var title: String { get }
    var badge: AnyView? { get }
}

struct SharedTabBar<Item: SharedTabBarItem>: View {
    @Binding var selectedTab: Item

    @Namespace private var animation

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Item.allCases), id: \.self) { tab in
                SharedTabBarButton(
                    item: tab,
                    selectedTab: $selectedTab,
                    namespace: animation
                )
            }
        }
        .frame(height: UIConstants.tabBarHeight)
        .materialBackground()
        .padding(.horizontal, UIConstants.defaultPadding)
    }
}

private struct SharedTabBarButton<Item: SharedTabBarItem>: View {
    let item: Item
    @Binding var selectedTab: Item

    let namespace: Namespace.ID

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                selectedTab = item
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .foregroundStyle(item == selectedTab ? Color.Material.Elements.active : .Material.Elements.inactive)
                    .font(.system(size: 24, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .overlay(alignment: .topTrailing) {
                        item.badge?
                            .offset(x: 4, y: -4)
                    }

                Text(item.title)
                    .font(.sub1)
                    .foregroundStyle(item == selectedTab ? Color.Material.Text.main : .Material.Elements.inactive)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if item == selectedTab {
                    RoundedRectangle(cornerRadius: UIConstants.mediumCornerRadius, style: .continuous)
                        .fill(Color.Material.Background.dark.opacity(0.8))
                        .lightShadow()
                        .overlay(
                            RoundedRectangle(cornerRadius: UIConstants.mediumCornerRadius, style: .continuous)
                                .stroke(Color.Material.Shape.lightBorder.opacity(0.8), lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "tab", in: namespace)
                }
            }
            .padding(4)
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
    }
}
