import SwiftUI

struct MainTabScreen: View {
    @StateObject private var contactsViewModel: ContactsListViewModel
    @State private var selectedTab: MainTab = .contacts

    init(appEnv: AppEnvironment) {
        _contactsViewModel = StateObject(
            wrappedValue: ContactsListViewModel(appEnv: appEnv)
        )
    }

    var body: some View {
        SharedTabBar(selectedTab: $selectedTab) {
            ZStack {
                StartScreen()
                    .mainTabVisible(selectedTab == .chats)

                ContactsListScreen(viewModel: contactsViewModel)
                    .mainTabVisible(selectedTab == .contacts)

                StartScreen()
                    .mainTabVisible(selectedTab == .settings)
            }
        }
        .task(id: selectedTab) {
            guard selectedTab == .contacts else { return }
            await contactsViewModel.activate()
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
}

private extension View {
    func mainTabVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
