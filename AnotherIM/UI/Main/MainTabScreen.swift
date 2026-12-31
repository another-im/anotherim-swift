import SwiftUI
import UIKit

/// The four tabs under a floating capsule (`MainTabBar`): over the system's tab view, its own bar hidden, on a phone and
/// in a narrow window, at the foot of the list column in the wide one. Each tab is built the first time it is shown
/// and kept, so its list stays where it was left; the selected tab tapped again sends its own list to the top
/// (style guide 4в2). The models are `MainScreen`'s, which also follows their events.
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
    /// the strip's folders and the open one, for the Chats tab's menu
    @State private var folders: [ChatListFolder] = []
    @State private var activeFolder = ChatListFolder.allID
    /// how much of the foot the floating bar takes
    @State private var barRoom: CGFloat = 0
    /// the selected tab tapped again so far, per tab: each list hears its own alone
    var listTopRequests: [MainTab: Int] = [:]
    var onReselect: (MainTab) -> Void = { _ in }
    var chatsMenu: ([ChatListFolder], String) -> [KitMenuEntry] = { _, _ in [] }

    /// the wide window's tabs shown so far, kept after
    @State private var shown: Set<MainTab> = []

    var body: some View {
        Group {
            if isWideWindow {
                wideTabs
            } else {
                narrowTabs
            }
        }
        .mainTabBar(MainTabBar(
            selectedTab: selectedTab,
            badges: [.chats: unread, .calls: missed],
            chatsMenu: { chatsMenu(folders, activeFolder) },
            onSelect: { tab in
                if tab == selectedTab { onReselect(tab) }
                selectedTab = tab
            }
        ), room: $barRoom)
        .onReceive(chats.$totalUnreadCount) { unread = Int(clamping: $0) }
        .onReceive(chats.$folders.removeDuplicates()) { folders = $0 }
        .onReceive(chats.$activeFolderID.removeDuplicates()) { activeFolder = $0 }
        .onReceive(calls.$totalUnseenMissedCount) { missed = Int(clamping: $0) }
    }

    private var wideTabs: some View {
        ZStack {
            ForEach(MainTab.allCases.filter { shown.contains($0) || $0 == selectedTab }, id: \.self) { tab in
                let isSelected = tab == selectedTab
                SizeWhileShown(isShown: isSelected) {
                    screen(for: tab)
                        .safeAreaPadding(.bottom, barRoom)
                }
                .opacity(isSelected ? 1 : 0)
                .allowsHitTesting(isSelected)
                .accessibilityHidden(!isSelected)
            }
        }
        .onChange(of: selectedTab, initial: true) { _, tab in
            shown.insert(tab)
        }
    }

    private var narrowTabs: some View {
        TabView(selection: $selectedTab) {
            ForEach(MainTab.bar, id: \.self) { tab in
                Tab(value: tab) {
                    screen(for: tab)
                        .safeAreaPadding(.bottom, barRoom)
                        .toolbarVisibility(.hidden, for: .tabBar)
                }
            }
        }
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
            SettingsScreen(viewModel: settings, presentation: .tab, chats: chats)
        }
    }
}

/// A tab gone from sight keeps the size it had, so a column dragged lays out the one tab seen.
struct SizeWhileShown: Layout {
    let isShown: Bool

    func makeCache(subviews _: Subviews) -> CGSize? {
        nil
    }

    func updateCache(_: inout CGSize?, subviews _: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout CGSize?) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache: inout CGSize?) {
        let size = isShown ? bounds.size : cache ?? bounds.size
        cache = size
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(size))
    }
}

enum MainTab: Hashable, CaseIterable {
    case chats
    case calls
    case contacts
    case settings

    /// in the bar's order
    static let bar: [MainTab] = [.calls, .contacts, .chats, .settings]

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
