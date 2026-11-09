import SwiftUI

/// The four tabs, on the system's tab bar. The models are made once and
/// kept; the chat list and the calls follow their events from the first
/// draw (both badges count while another tab is up), the contacts only
/// while their tab is selected.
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
        // The system's tab bar (the user, 2026-11-10: the drawn one "looks
        // ugly"), in Telegram's order: Liquid Glass on iOS 26, the classic
        // bar before it, badges and VoiceOver its own. The tabs are built
        // the first time they are shown and kept; the contacts follow their
        // events only while selected (`activate`/`deactivate` below).
        TabView(selection: $selectedTab) {
            Tab(MainTab.contacts.title, systemImage: MainTab.contacts.icon, value: MainTab.contacts) {
                ContactsListScreen(viewModel: contactsViewModel)
            }

            Tab(MainTab.calls.title, systemImage: MainTab.calls.icon, value: MainTab.calls) {
                CallsListScreen(
                    viewModel: callsListViewModel,
                    isActive: selectedTab == .calls
                )
            }
            .badge(Int(clamping: callsListViewModel.totalUnseenMissedCount))

            Tab(MainTab.chats.title, systemImage: MainTab.chats.icon, value: MainTab.chats) {
                ChatsListScreen(
                    viewModel: chatsListViewModel,
                    onNewChat: {
                        selectedTab = .contacts
                    }
                )
            }
            .badge(Int(clamping: chatsListViewModel.totalUnreadCount))

            Tab(MainTab.settings.title, systemImage: MainTab.settings.icon, value: MainTab.settings) {
                SettingsScreen(
                    viewModel: settingsViewModel,
                    presentation: .tab
                )
            }
        }
        // Our accent, not the system's blue, on the selected tab and the badges' bar.
        .tint(SharedStyle.Colors.Elements.active)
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

enum MainTab: Hashable {
    case chats
    case calls
    case contacts
    case settings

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
            return "bubble.left.and.bubble.right"

        case .calls:
            return "phone"

        case .contacts:
            return "person.crop.circle"

        case .settings:
            return "gearshape"
        }
    }
}
