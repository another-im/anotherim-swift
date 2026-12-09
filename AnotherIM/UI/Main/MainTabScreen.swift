import SwiftUI

/// The four tabs. On a phone and in a narrow window, the system's tab bar (the user, 2026-11-10: the drawn one
/// "looks ugly"); in the wide window the rail picks the tab and the list column shows it. Each tab is built the
/// first time it is shown and kept, so its list stays where it was left; the selected tab tapped again sends
/// its own list to the top (style guide 4в2). The models are `MainScreen`'s.
struct MainTabScreen: View {
    @Environment(\.isWideWindow) private var isWideWindow
    @Binding var selectedTab: MainTab
    @ObservedObject var contacts: ContactsListViewModel
    @ObservedObject var chats: ChatsListViewModel
    @ObservedObject var calls: CallsListViewModel
    let settings: SettingsViewModel
    /// the selected tab tapped again so far, per tab: each list hears its own alone
    var listTopRequests: [MainTab: Int] = [:]
    var onReselect: (MainTab) -> Void = { _ in }

    /// the wide window's tabs shown so far, kept after
    @State private var shown: Set<MainTab> = []

    var body: some View {
        if isWideWindow {
            wideTabs
        } else {
            tabBar
        }
    }

    private var wideTabs: some View {
        ZStack {
            ForEach(MainTab.allCases.filter { shown.contains($0) || $0 == selectedTab }, id: \.self) { tab in
                let isSelected = tab == selectedTab
                screen(for: tab)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
            }
        }
        .onChange(of: selectedTab, initial: true) { _, tab in
            shown.insert(tab)
        }
    }

    /// Telegram's order, Liquid Glass on iOS 26, the classic bar before it; badges and VoiceOver the system's.
    private var tabBar: some View {
        TabView(selection: Binding(
            get: { selectedTab },
            set: { tab in
                if tab == selectedTab { onReselect(tab) }
                selectedTab = tab
            }
        )) {
            Tab(MainTab.contacts.title, systemImage: MainTab.contacts.icon, value: MainTab.contacts) {
                screen(for: .contacts)
            }

            Tab(MainTab.calls.title, systemImage: MainTab.calls.icon, value: MainTab.calls) {
                screen(for: .calls)
            }
            .badge(Int(clamping: calls.totalUnseenMissedCount))

            Tab(MainTab.chats.title, systemImage: MainTab.chats.icon, value: MainTab.chats) {
                screen(for: .chats)
            }
            .badge(Int(clamping: chats.totalUnreadCount))

            Tab(MainTab.settings.title, systemImage: MainTab.settings.icon, value: MainTab.settings) {
                screen(for: .settings)
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
    }

    private func screen(for tab: MainTab) -> some View {
        content(for: tab)
            .environment(\.listTopRequests, listTopRequests[tab] ?? 0)
    }

    @ViewBuilder
    private func content(for tab: MainTab) -> some View {
        switch tab {
        case .contacts:
            ContactsListScreen(viewModel: contacts)

        case .calls:
            CallsListScreen(viewModel: calls, isActive: selectedTab == .calls)

        case .chats:
            ChatsListScreen(viewModel: chats, onNewChat: { selectedTab = .contacts })

        case .settings:
            SettingsScreen(viewModel: settings, presentation: .tab)
        }
    }
}

/// The wide window's rail: the chat folders with their counts, then the contacts and the calls, the settings at
/// the foot. The item already open clicked again sends its list to the top (style guide 4в2). The workspaces'
/// place (style guide 4в13) is the folders' until workspaces exist.
struct MainRail: View {
    @Binding var selectedTab: MainTab
    @ObservedObject var chats: ChatsListViewModel
    @ObservedObject var calls: CallsListViewModel
    /// left free at the top for the Mac's traffic lights
    var topRoom: CGFloat = 0
    var onReselect: (MainTab) -> Void = { _ in }

    var body: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            ForEach(chats.folders) { folder in
                let isSelected = selectedTab == .chats && chats.activeFolderID == folder.id
                item(
                    title: folder.title,
                    icon: Self.icon(of: folder),
                    badge: chats.folderUnreadCounts[folder.id] ?? 0,
                    isSelected: isSelected
                ) {
                    if isSelected {
                        onReselect(.chats)
                    } else {
                        selectedTab = .chats
                        chats.selectFolder(folder.id)
                    }
                }
            }
            item(tab: .contacts)
            item(tab: .calls, badge: Int(clamping: calls.totalUnseenMissedCount))
            Spacer(minLength: 0)
            item(tab: .settings)
        }
        .padding(.vertical, SharedStyle.Space.x16)
        .padding(.top, topRoom)
        .padding(.horizontal, SharedStyle.Space.x4)
        .frame(maxHeight: .infinity)
        .background(SharedStyle.Colors.Background.light)
    }

    private func item(tab: MainTab, badge: Int = 0) -> some View {
        item(title: tab.title, icon: tab.icon, badge: badge, isSelected: selectedTab == tab) {
            if selectedTab == tab {
                onReselect(tab)
            } else {
                selectedTab = tab
            }
        }
    }

    private func item(title: String, icon: String, badge: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: SharedStyle.Rail.titleSpacing) {
                Image(systemName: icon)
                    .font(SharedStyle.Fonts.title3)
                    .frame(minHeight: SharedStyle.Fonts.element(SharedStyle.Rail.iconHeight))
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            KitCountBadge(count: UInt64(badge))
                                .alignmentGuide(.trailing) { $0[HorizontalAlignment.center] }
                                .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                        }
                    }
                Text(title)
                    .font(SharedStyle.Fonts.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Rail.itemPadding)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                        .fill(SharedStyle.Colors.Elements.active.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(badge > 0 ? String(localized: "ChatsList.folder.unreadCount", defaultValue: "\(badge) unread") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static func icon(of folder: ChatListFolder) -> String {
        switch folder.id {
        case ChatListFolder.allID: return "bubble.left.and.bubble.right"
        case ChatListFolder.unreadID: return "text.bubble"
        case ChatListFolder.groupsID: return "person.2"
        default: return "folder"
        }
    }
}

enum MainTab: Hashable, CaseIterable {
    case chats
    case calls
    case contacts
    case settings

    var title: String {
        switch self {
        case .chats: String(localized: .tabsNameConversations)
        case .calls: String(localized: .tabsNameCalls)
        case .contacts: String(localized: .tabsNameContacts)
        case .settings: String(localized: .tabsNameSettings)
        }
    }

    var icon: String {
        switch self {
        case .chats: "bubble.left.and.bubble.right"
        case .calls: "phone"
        case .contacts: "person.crop.circle"
        case .settings: "gearshape"
        }
    }
}
