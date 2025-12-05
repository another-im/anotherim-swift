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
        .background(
            RoundedRectangle(cornerRadius: UIConstants.bigCornerRadius, style: .continuous)
                .fill(.regularMaterial)
                .stroke(Color.white.opacity(0.8), lineWidth: 1)
                .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 4)
                .shadow(color: Color.black.opacity(0.04), radius: 4, x: 0, y: 2)
        )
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if item == selectedTab {
                    RoundedRectangle(cornerRadius: UIConstants.bigCornerRadius, style: .continuous)
                        .fill(Color.Material.Background.light.opacity(0.85))
                        .shadow(color: Color.Material.Shape.black.opacity(0.08), radius: 6, x: 0, y: 3)
                        .overlay(
                            RoundedRectangle(cornerRadius: UIConstants.bigCornerRadius, style: .continuous)
                                .stroke(Color.Material.Background.dark, lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "tab", in: namespace)
                }
            }
            .padding(4)
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
    }
}
