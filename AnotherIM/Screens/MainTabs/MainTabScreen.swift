import SwiftUI

struct MainTabScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var selectedTab: MainTab = .contacts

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
    func rootView(env: AppEnvironment) -> some View {
        switch self {
        case .chats:
            ChatsCutoverPlaceholder()
        case .contacts:
            ContactsListScreen(viewModel: .init(appEnv: env))
        case .settings:
            SettingsScreen(viewModel: .init(appEnv: env))
        }
    }
}

private struct ChatsCutoverPlaceholder: View {
    var body: some View {
        ContentUnavailableView {
            Label(L10n.Tabs.Name.conversations, systemImage: "bubble.left")
        } description: {
            Text("Message timeline integration continues in patch 3.")
        }
        .sharedTopBar(
            title: L10n.Tabs.Name.conversations,
            subtitle: nil
        )
        .background(Color.Material.Background.light)
    }
}
