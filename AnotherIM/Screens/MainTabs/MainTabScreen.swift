import SwiftUI

/// The four tabs. The chat list is always there (its badge and its scroll
/// position live on); the other tabs are built only while selected, so a
/// tab out of sight neither redraws on its model's changes nor, for the
/// contacts, follows the events. The models are made once and kept.
struct MainTabScreen: View {
    /// Not observed: the tabs read the environment themselves, and only the
    /// accounts revision is acted on here (`onReceive`), so no other
    /// published change of the environment redraws the tab bar.
    private let appEnv: AppEnvironment
    @StateObject private var contactsViewModel: ContactsListViewModel
    @StateObject private var chatsListViewModel: ChatsListViewModel
    @StateObject private var callsListViewModel: CallsListViewModel
    @StateObject private var settingsViewModel: SettingsViewModel
    @State private var selectedTab: MainTab = .chats

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        _contactsViewModel = StateObject(wrappedValue: ContactsListViewModel(appEnv: appEnv))
        _chatsListViewModel = StateObject(wrappedValue: ChatsListViewModel(appEnv: appEnv))
        _callsListViewModel = StateObject(wrappedValue: CallsListViewModel(appEnv: appEnv))
        _settingsViewModel = StateObject(wrappedValue: SettingsViewModel(appEnv: appEnv))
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
                    ChatsListScreen(
                        viewModel: chatsListViewModel,
                        onNewChat: {
                            selectedTab = .contacts
                        }
                    )
                    .mainTabVisible(selectedTab == .chats)

                    switch selectedTab {
                    case .contacts:
                        ContactsListScreen(viewModel: contactsViewModel)

                    case .calls:
                        CallsListScreen(
                            viewModel: callsListViewModel,
                            isActive: true
                        )

                    case .settings:
                        SettingsScreen(
                            viewModel: settingsViewModel,
                            presentation: .tab
                        )

                    case .chats:
                        EmptyView()
                    }
                }
            }
        )
        // The list and the calls follow their events from the first draw
        // on: both badges count while another tab is up.
        .task {
            await chatsListViewModel.activate()
        }
        .task {
            await callsListViewModel.activate()
        }
        .task(id: selectedTab) {
            if selectedTab == .contacts {
                await contactsViewModel.activate()
            }
        }
        .onChange(of: selectedTab) { old, _ in
            if old == .contacts {
                contactsViewModel.deactivate()
            }
        }
        // The messages opened again after a stay away, the screens kept:
        // the lists read again what came meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: .appMessagesReopened)) { _ in
            Task {
                await chatsListViewModel.refresh()
            }
            Task {
                await callsListViewModel.refresh()
            }
            if selectedTab == .contacts {
                Task {
                    await contactsViewModel.refresh()
                }
            }
        }
        .onReceive(appEnv.$accountsRevision.removeDuplicates().dropFirst()) { _ in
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
