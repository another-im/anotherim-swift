import SwiftfulRouting
import SwiftUI

/// Represents tab in tab bar. To add new tab create new case, add all properties and place new case in desirable position in allCases array
private enum Tab: CaseIterable {
    case chats
    case contacts
    case settings
    
    static let allCases: [Tab] = [.contacts, .chats, .settings]
    
    var title: String {
        switch self {
        case .chats:
            return L10n.Tabs.Name.conversations
            
        case .contacts:
            return L10n.Tabs.Name.contacts
            
        case .settings:
            return L10n.Tabs.Name.settings
        }
    }
    
    var icon: String {
        switch self {
        case .chats:
            return "bubble.left.fill"
            
        case .contacts:
            return "person.2.fill"
            
        case .settings:
            return "gearshape.fill"
        }
    }
    
    @ViewBuilder
    @MainActor
    var rootView: some View {
        switch self {
        case .chats:
            RouterView { _ in
                ChatsListScreen()
            }
            
        case .contacts:
            RouterView { _ in
                ContactsScreen()
            }
            
        case .settings:
            RouterView { _ in
                SettingsScreen()
                    .environment(\.settingsParent, .main)
            }
        }
    }
}

struct MainTabScreen: View {
    @State private var selectedTab: Tab = .chats
    
    @State private var isKeyboardVisible = false
    
    var body: some View {
        VStack(spacing: 0) {
            selectedTab.rootView
            
            if !isKeyboardVisible {
                TabBar(selectedTab: $selectedTab)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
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
        .frame(height: 55)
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
