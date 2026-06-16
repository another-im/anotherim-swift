import SwiftUI

struct MainTabScreen: View {
    @State private var selectedTab: MainTab = .chats

    var body: some View {
        SharedTabBar(selectedTab: $selectedTab) {
            selectedTab.rootView
        }
    }
}

private enum MainTab: SharedTabBarItem {
    case contacts
    case chats
    case settings

    static let allCases: [MainTab] = [.contacts, .chats, .settings]

    var title: String {
        switch self {
        case .contacts:
            L10n.Tabs.Name.contacts

        case .chats:
            L10n.Tabs.Name.conversations

        case .settings:
            L10n.Tabs.Name.settings
        }
    }

    var icon: String {
        switch self {
        case .contacts:
            "person.2.fill"

        case .chats:
            "bubble.left.fill"

        case .settings:
            "gearshape.fill"
        }
    }

    var badge: AnyView? {
        nil
    }

    @MainActor
    @ViewBuilder
    var rootView: some View {
        switch self {
        case .contacts:
            MainTabPlaceholderScreen(
                title: L10n.Tabs.Name.contacts,
                message: "Contacts will be restored next.",
                systemImage: "person.2.fill"
            )

        case .chats:
            MainTabPlaceholderScreen(
                title: L10n.Tabs.Name.conversations,
                message: "Chats will be restored later.",
                systemImage: "bubble.left.fill"
            )

        case .settings:
            MainTabPlaceholderScreen(
                title: L10n.Tabs.Name.settings,
                message: "Settings will be restored later.",
                systemImage: "gearshape.fill"
            )
        }
    }
}

private struct MainTabPlaceholderScreen: View {
    let title: String
    let message: String
    let systemImage: String

    var body: some View {
        NavigationStack {
            VStack(spacing: UIConstants.defaultSpacing) {
                Image(systemName: systemImage)
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(Color.Material.Elements.inactive)
                    .symbolRenderingMode(.hierarchical)

                Text(message)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
                    .multilineTextAlignment(.center)
            }
            .padding(UIConstants.defaultPadding)
            .padding(.bottom, UIConstants.tabBarHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.Material.Background.light)
            .navigationTitle(title)
        }
    }
}
