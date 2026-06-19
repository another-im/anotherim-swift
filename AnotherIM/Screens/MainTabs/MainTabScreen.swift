import SwiftfulRouting
import SwiftUI

struct MainTabScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var selectedTab: MainTab = .chats

    var body: some View {
        SharedTabBar(selectedTab: $selectedTab) {
            selectedTab.rootView(env: env)
        }
    }
}

enum MainTab: SharedTabBarItem {
    case chats
    case contacts
    case settings

    static let allCases: [MainTab] = [.contacts, .chats, .settings]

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
        nil
    }

    @ViewBuilder
    @MainActor
    func rootView(env _: AppEnvironment) -> some View {
        switch self {
        case .chats:
            StartScreen()
            // ChatsListScreen(viewModel: .init(appEnv: env))

        case .contacts:
            StartScreen()
            // ContactsListScreen(viewModel: .init(appEnv: env))

        case .settings:
            // SettingsScreen()
            //     .environment(\.settingsParent, .main)
            StartScreen()
        }
    }
}
