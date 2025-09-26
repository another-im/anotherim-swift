import SwiftfulRouting
import SwiftUI

struct MainTabScreen: View {
    @State private var selectedTab: Tab = .chats
    
    var body: some View {
        ZStack(alignment: .bottom) {
            selectedTab.rootView
            
            TabBar(selectedTab: $selectedTab)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private struct TabBar: View {
    @Binding var selectedTab: Tab

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    TabBarButton(buttonType: tab, selectedTab: $selectedTab)
                }
            }
        }
        .frame(height: UIConstants.tabBarHeight)
        .background(.ultraThinMaterial)
    }
}

private struct TabBarButton: View {
    let buttonType: Tab

    @Binding var selectedTab: Tab

    var body: some View {
        Button(
            action: {
                selectedTab = buttonType
            }, label: {
                VStack(spacing: 2) {
                    Image(systemName: buttonType.icon)
                        .foregroundStyle(buttonType == selectedTab ? Color.Material.Elements.active : .Material.Elements.inactive)
                        .font(.system(size: 24, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .overlay(alignment: .topTrailing) {
                            buttonType.badge
                                .offset(x: 4, y: -4)
                        }

                    Text(buttonType.title)
                        .font(.sub1)
                        .foregroundStyle(buttonType == selectedTab ? Color.Material.Text.main : .Material.Elements.inactive)

                    Spacer()
                }
                .padding(.top, 5)
                .frame(maxWidth: .infinity)
            })
        .sensoryFeedback(.selection, trigger: selectedTab)
    }
}
