import SwiftUI

/// The four tabs. On a phone (and a narrow window) on the system's tab bar;
/// in the wide window the rail (`MainRail`) picks the tab and this shows it
/// alone in the list column. The models are `MainScreen`'s, which also
/// follows their events.
struct MainTabScreen: View {
    @Environment(\.isWideWindow) private var isWideWindow
    @Binding var selectedTab: MainTab
    @ObservedObject var contacts: ContactsListViewModel
    @ObservedObject var chats: ChatsListViewModel
    @ObservedObject var calls: CallsListViewModel
    let settings: SettingsViewModel
    /// The selected tab clicked again so far, per tab, each tab's list told of its own alone.
    var listTopRequests: [MainTab: Int] = [:]
    /// The selected tab tapped again on the tab bar.
    var onReselect: (MainTab) -> Void = { _ in }

    var body: some View {
        if isWideWindow {
            wideTabs
        } else {
            tabBar
        }
    }

    /// The wide window's tabs, all kept as the tab bar keeps them, so each list stays where it was
    /// left; only the selected one is shown.
    private var wideTabs: some View {
        ZStack {
            ForEach([MainTab.chats, .contacts, .calls, .settings], id: \.self) { tab in
                let isSelected = tab == selectedTab
                screen(for: tab)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
            }
        }
    }

    /// The system's tab bar (the user, 2026-11-10: the drawn one "looks
    /// ugly"), in Telegram's order: Liquid Glass on iOS 26, the classic bar
    /// before it, badges and VoiceOver its own. The tabs are built the first
    /// time they are shown and kept.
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
        // Our accent, not the system's blue, on the selected tab and the badges' bar.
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

/// The wide window's rail, as Telegram for macOS has it: the chat folders
/// with their unread counts, then the contacts and the calls, the settings
/// at the foot.
struct MainRail: View {
    @Binding var selectedTab: MainTab
    @ObservedObject var chats: ChatsListViewModel
    @ObservedObject var calls: CallsListViewModel
    /// Left free at the top for the Mac's traffic lights (MainScreen).
    var topRoom: CGFloat = 0
    /// The selected item clicked again, with its tab.
    var onReselect: (MainTab) -> Void = { _ in }

    var body: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            ForEach(chats.folders) { folder in
                item(
                    title: folder.title,
                    icon: Self.icon(of: folder),
                    badge: chats.folderUnreadCounts[folder.id] ?? 0,
                    isSelected: selectedTab == .chats && chats.activeFolderID == folder.id
                ) {
                    if selectedTab == .chats, chats.activeFolderID == folder.id {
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
                    .font(.system(size: SharedStyle.Rail.iconSize))
                    .frame(height: SharedStyle.Rail.iconHeight)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            SharedUnreadBadge(count: UInt64(badge))
                                .offset(x: 12, y: -6)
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
                    RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                        .fill(SharedStyle.Colors.Elements.active.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

extension View {
    /// A list in the wide window's column, sent back to its top when the rail's selected item
    /// is clicked again.
    func scrollsToTopOnReselect() -> some View {
        modifier(ScrollsToTopOnReselect())
    }

    /// A list sent back to its top each time `requests` changes.
    func scrollsToTop(on requests: Int) -> some View {
        modifier(ScrollsToTop(requests: requests))
    }

    /// A form sent back to its top each time `requests` changes. A form does not follow
    /// `scrollPosition` or `ScrollViewReader` reliably, so its own scroll view is moved.
    func formScrollsToTop(on requests: Int) -> some View {
        background(FormTopScroller(requests: requests))
    }
}

private struct FormTopScroller: UIViewRepresentable {
    let requests: Int

    final class Coordinator {
        var requests: Int

        init(requests: Int) {
            self.requests = requests
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(requests: requests)
    }

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard context.coordinator.requests != requests else { return }
        context.coordinator.requests = requests
        guard let scrollView = Self.nearestScrollView(around: view) else { return }
        let top = CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top)
        scrollView.setContentOffset(top, animated: true)
    }

    /// The closest scroll view among the probe's ancestors' descendants, nearest level first.
    private static func nearestScrollView(around view: UIView) -> UIScrollView? {
        var ancestor = view.superview
        while let current = ancestor {
            var level = current.subviews
            while !level.isEmpty {
                if let found = level.first(where: { $0 is UIScrollView }) as? UIScrollView {
                    return found
                }
                level = level.flatMap(\.subviews)
            }
            ancestor = current.superview
        }
        return nil
    }
}

private struct ScrollsToTopOnReselect: ViewModifier {
    @Environment(\.listTopRequests) private var requests

    func body(content: Content) -> some View {
        content.scrollsToTop(on: requests)
    }
}

private struct ScrollsToTop: ViewModifier {
    let requests: Int
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: requests) {
                withAnimation { position.scrollTo(edge: .top) }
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
