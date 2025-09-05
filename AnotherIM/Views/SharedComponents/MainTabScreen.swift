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
            Rectangle()
                .frame(maxWidth: .infinity)
                .frame(height: 0.2)
                .foregroundStyle(Color.Material.Shape.separator)
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    TabBarButton(buttonType: tab, selectedTab: $selectedTab)
                }
            }
        }
        .background(Color.Material.Background.dark)
        .frame(height: UIConstants.tabBarHeight)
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
                    Text(buttonType.title)
                        .font(.sub1)
                        .foregroundStyle(buttonType == selectedTab ? Color.Material.Text.main : .Material.Elements.inactive)
                    
                    Spacer()
                }
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
            })
    }
}
