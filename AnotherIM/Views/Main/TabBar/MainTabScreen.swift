import SwiftUI
import SwiftfulRouting

struct MainTabScreen: View {
    @State private var selectedTab: Tab = .chats

    var body: some View {
        ZStack(alignment: .bottom) {
            selectedTab.rootView

            SharedTabBar(selectedTab: $selectedTab)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

// MARK: - Model

/// Represents tab in tab bar. To add new tab create new case, add all properties and place new case in desirable position in allCases array
enum Tab: SharedTabBarItem {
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

    var badge: AnyView? {
        switch self {
        case .settings:
            AnyView(
                SettingsBadge()
            )

        default:
            nil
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

// MARK: - Badges

private struct SettingsBadge: View {
    @AppStorage("encryptionEnabled") private var raw: Data?
    
    private var encryptionEnabled: Bool {
        raw.flatMap { try? JSONDecoder().decode(Bool.self, from: $0) } ?? true
    }

    var body: some View {
        if !encryptionEnabled {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.Material.Background.light, Color.Rainbow.red800)
                .font(.body3)
        }
    }
}
