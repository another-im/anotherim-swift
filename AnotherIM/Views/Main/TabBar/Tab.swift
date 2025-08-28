import SwiftUICore
import SwiftfulRouting

/// Represents tab in tab bar. To add new tab create new case, add all properties and place new case in desirable position in allCases array
enum Tab: CaseIterable {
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
            ChatsListScreen()
            
        case .contacts:
            ContactsScreen()
            
        case .settings:
            SettingsScreen()
                .environment(\.settingsParent, .main)
        }
    }
}
