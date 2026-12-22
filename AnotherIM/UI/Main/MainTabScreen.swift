import SwiftUI
import UIKit

/// The four tabs. On a phone and in a narrow window, the system's tab bar (the user, 2026-11-10: the drawn one
/// "looks ugly"); in the wide window the rail picks the tab and the list column shows it. Each tab is built the
/// first time it is shown and kept, so its list stays where it was left; the selected tab tapped again sends
/// its own list to the top (style guide 4в2). The models are `MainScreen`'s, which also follows their events.
struct MainTabScreen: View {
    @Environment(\.isWideWindow) private var isWideWindow
    @Binding var selectedTab: MainTab
    let contacts: ContactsListViewModel
    let chats: ChatsListViewModel
    let calls: CallsListViewModel
    let settings: SettingsViewModel
    /// the badges alone are watched here: each list redraws itself
    @State private var unread = 0
    @State private var missed = 0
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
                .onReceive(chats.$totalUnreadCount) { unread = Int(clamping: $0) }
                .onReceive(calls.$totalUnseenMissedCount) { missed = Int(clamping: $0) }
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
            .badge(missed)

            Tab(MainTab.chats.title, systemImage: MainTab.chats.icon, value: MainTab.chats) {
                screen(for: .chats)
            }
            .badge(unread)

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

/// The wide window's rail: the chats, the contacts and the calls, the settings at the foot; the folders are the
/// list's capsules (style guide 4в13, "оставляй как у нас"). The item already open clicked again sends its list
/// to the top (style guide 4в2).
struct MainRail: View {
    @Binding var selectedTab: MainTab
    @ObservedObject var chats: ChatsListViewModel
    @ObservedObject var calls: CallsListViewModel
    /// left free at the top for the Mac's traffic lights
    var topRoom: CGFloat = 0
    var onReselect: (MainTab) -> Void = { _ in }

    var body: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            item(tab: .chats, badge: Int(clamping: chats.totalUnreadCount))
            Divider()
                .padding(.horizontal, SharedStyle.Space.x8)
                .padding(.vertical, SharedStyle.Space.x4)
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
        let isSelected = selectedTab == tab
        return Button {
            if isSelected {
                onReselect(tab)
            } else {
                selectedTab = tab
            }
        } label: {
            VStack(spacing: SharedStyle.Rail.titleSpacing) {
                Image(systemName: tab.icon)
                    .font(SharedStyle.Fonts.title3)
                    .frame(minHeight: SharedStyle.Fonts.element(SharedStyle.Rail.iconHeight))
                    .railBadge(badge)
                Text(tab.title)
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
        .accessibilityLabel(tab.title)
        .accessibilityValue(badge > 0 ? String(localized: "ChatsList.folder.unreadCount", defaultValue: "\(badge) unread") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension View {
    /// a rail item's count beside its icon's top corner, out past it rather than over it
    func railBadge(_ count: Int) -> some View {
        overlay(alignment: .topTrailing) {
            if count > 0 {
                Color.clear
                    .frame(width: 0, height: 0)
                    .overlay(alignment: .leading) {
                        KitCountBadge(count: UInt64(count))
                            .fixedSize()
                    }
            }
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

extension View {
    /// A list or a form sent back to its top each time `requests` changes. The scroll view is moved
    /// by a probe beside it, so nothing is bound to the offset and a scroll redraws nothing here.
    func scrollsToTop(on requests: Int) -> some View {
        background(ListTopScroller(requests: requests))
    }

    /// The same, from the tab's own reselects (`listTopRequests`).
    func scrollsToTopOnReselect() -> some View {
        modifier(ScrollsToTopOnReselect())
    }
}

private struct ScrollsToTopOnReselect: ViewModifier {
    @Environment(\.listTopRequests) private var requests

    func body(content: Content) -> some View {
        content.scrollsToTop(on: requests)
    }
}

private struct ListTopScroller: UIViewRepresentable {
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
