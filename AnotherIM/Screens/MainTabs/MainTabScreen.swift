import SwiftUI

struct MainTabScreen: View {
    @ObservedObject private var appEnv: AppEnvironment
    @StateObject private var contactsViewModel: ContactsListViewModel
    @StateObject private var chatsListViewModel: ChatsListViewModel
    @StateObject private var callsListViewModel: CallsListViewModel
    @State private var selectedTab: MainTab = .chats

    init(appEnv: AppEnvironment) {
        _appEnv = ObservedObject(wrappedValue: appEnv)
        _contactsViewModel = StateObject(wrappedValue: ContactsListViewModel(appEnv: appEnv))
        _chatsListViewModel = StateObject(wrappedValue: ChatsListViewModel(appEnv: appEnv))
        _callsListViewModel = StateObject(wrappedValue: CallsListViewModel(appEnv: appEnv))
    }

    var body: some View {
        SharedTabBar(
            selectedTab: $selectedTab,
            badgeCount: { tab in
                switch tab {
                case .chats:
                    return chatsListViewModel.totalUnreadCount

                case .calls:
                    return callsListViewModel.totalUnseenMissedCount

                case .contacts, .settings:
                    return 0
                }
            },
            tabViews: {
                ZStack {
                    ContactsListScreen(viewModel: contactsViewModel)
                        .mainTabVisible(selectedTab == .contacts)

                    CallsListScreen(
                        viewModel: callsListViewModel,
                        isActive: selectedTab == .calls
                    )
                    .mainTabVisible(selectedTab == .calls)

                    ChatsListScreen(
                        viewModel: chatsListViewModel,
                        onNewChat: {
                            selectedTab = .contacts
                        }
                    )
                    .mainTabVisible(selectedTab == .chats)

                    SettingsScreen(
                        viewModel: SettingsViewModel(appEnv: appEnv),
                        presentation: .tab
                    )
                    .mainTabVisible(selectedTab == .settings)
                }
            }
        )
        .task {
            await callsListViewModel.activate()
        }
        .task(id: selectedTab) {
            switch selectedTab {
            case .chats:
                await chatsListViewModel.activate()

            case .contacts:
                await contactsViewModel.activate()

            case .calls, .settings:
                break
            }
        }
        .onChange(of: appEnv.accountsRevision) { _, _ in
            Task {
                await chatsListViewModel.accountsDidChange()
            }
            Task {
                await contactsViewModel.accountsDidChange()
            }
            Task {
                await callsListViewModel.accountsDidChange()
            }
        }
    }
}

enum MainTab: SharedTabBarItem {
    case chats
    case calls
    case contacts
    case settings

    static let allCases: [MainTab] = [.contacts, .calls, .chats, .settings]

    var title: String {
        switch self {
        case .chats:
            return String(localized: .tabsNameConversations)

        case .calls:
            return String(localized: .tabsNameCalls)

        case .contacts:
            return String(localized: .tabsNameContacts)

        case .settings:
            return String(localized: .tabsNameSettings)
        }
    }

    var icon: String {
        switch self {
        case .chats:
            return "bubble.left.fill"

        case .calls:
            return "phone.fill"

        case .contacts:
            return "person.2.fill"

        case .settings:
            return "gearshape.fill"
        }
    }
}

private extension View {
    func mainTabVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
