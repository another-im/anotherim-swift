import SwiftfulRouting
import SwiftUI

/// The tabs' models, held and not observed: a row landing in one list redraws that list, not the window.
@MainActor private final class MainModels: ObservableObject {
    let contacts: ContactsListViewModel
    let chats: ChatsListViewModel
    let calls: CallsListViewModel
    let settings: SettingsViewModel

    init(appEnv: AppEnvironment) {
        contacts = ContactsListViewModel(appEnv: appEnv)
        chats = ChatsListViewModel(appEnv: appEnv)
        calls = CallsListViewModel(appEnv: appEnv)
        settings = SettingsViewModel(appEnv: appEnv)
    }
}

/// The window. Below `wideWidth` -- a phone, a narrow Mac or iPad window --
/// there is room for one pane: the tabs on a floating bar, a chat pushed
/// over them. A wide one is laid out as Telegram for macOS lays out its
/// window: a rail of the folders, the selected tab's list with the tabs'
/// bar at its foot, the open chat, and the chat's info as a panel at the right.
///
/// The models are made here, once, so a resize across the line keeps them;
/// the list's stack keeps one place in the tree in both layouts. A chat open
/// in the pane stays there while the window is narrow and comes back when it
/// is wide again.
struct MainScreen: View {
    /// Below it the rail, the list and a chat do not fit side by side.
    static let wideWidth: CGFloat = 760
    static let railWidth = SharedStyle.Rail.width
    /// The list column's width, as Telegram for macOS draws it at its default.
    static let listWidth: CGFloat = 320
    static let infoWidth: CGFloat = 320
    /// What the chat keeps beside an open info panel; with less the panel
    /// is laid over the chat's right side instead, a drawer.
    static let chatMinimumWidth: CGFloat = 440

    /// Not observed: the screens read the environment themselves, and only
    /// the accounts revision is acted on here (`onReceive`).
    private let appEnv: AppEnvironment
    @StateObject private var models: MainModels
    @State private var selectedTab: MainTab
    @State private var pane = ChatPane()
    @State private var settingsPane = SettingsPane()
    /// ⌘F's so far (`MainCommands`), for the chat list's search field.
    @State private var searchRequests = 0
    /// The tab bar's selected item tapped again so far, per tab, for its list (`listTopRequests`).
    @State private var listTopRequests: [MainTab: Int] = [:]
    @State private var showsFolders = false
    @Environment(\.callBarShown) private var callBarShown

    init(appEnv: AppEnvironment, selectedTab: MainTab = .chats) {
        self.appEnv = appEnv
        _selectedTab = State(initialValue: selectedTab)
        _models = StateObject(wrappedValue: MainModels(appEnv: appEnv))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let isWide = width >= Self.wideWidth
            let infoFits = width >= Self.railWidth + Self.listWidth + Self.chatMinimumWidth + Self.infoWidth
            // On the Mac the wide window's panes run under the hidden title
            // bar, as anotherim-js's do, and the rail's top is left to the
            // traffic lights: the title bar's height, which the window gives
            // as its top safe area (none in full screen). Read from the
            // window alone, never from a bar, so no bar can move it
            // (MacWindowChrome). A narrow window keeps its panes below, and
            // so does a wide one under a call's bar, which takes the title
            // bar's place under the traffic lights: the top inset is then the
            // title bar's and the bar's, counted once.
            let titlebarRoom = isWide && MacWindowChrome.drawsUnderTitlebar && !callBarShown ? geometry.safeAreaInsets.top : 0
            HStack(spacing: 0) {
                if isWide {
                    MainRail(
                        selectedTab: $selectedTab,
                        chats: models.chats,
                        topRoom: titlebarRoom
                    )
                    .frame(width: Self.railWidth)
                    PaneSeparator()
                }
                RouterView { _ in
                    MainTabScreen(
                        selectedTab: $selectedTab,
                        contacts: models.contacts,
                        chats: models.chats,
                        calls: models.calls,
                        settings: models.settings,
                        listTopRequests: listTopRequests,
                        onReselect: reselect,
                        chatsMenu: chatsMenu
                    )
                    .xmppLinks(.main)
                    .noticeTaps()
                    .privacySyncedToast()
                    .modifier(WebxdcGoodbye(host: appEnv.webxdc))
                }
                // The tabs drawn as on a phone, not as the iPad's bar over
                // the window's top.
                .environment(\.horizontalSizeClass, .compact)
                .environment(\.listColumnBarBackground, isWide ? .color(SharedStyle.Colors.Background.light) : nil)
                .modifier(WebxdcStage(host: appEnv.webxdc))
                .frame(width: isWide ? Self.listWidth : width)

                if isWide {
                    PaneSeparator()
                    // the chat stays under the settings, so it is found where it was left
                    let isCovered = selectedTab == .settings
                    ZStack {
                        HStack(spacing: 0) {
                            ChatPaneView(pane: pane)
                                .frame(maxWidth: .infinity)
                                .overlay(alignment: .trailing) {
                                    if !infoFits, pane.showsInfo {
                                        InfoDrawer(pane: pane)
                                    }
                                }
                            if infoFits, pane.showsInfo {
                                PaneSeparator()
                                ChatInfoPaneView(pane: pane)
                                    .frame(width: Self.infoWidth)
                            }
                        }
                        .opacity(isCovered ? 0 : 1)
                        .allowsHitTesting(!isCovered)
                        .accessibilityHidden(isCovered)
                        .environment(\.isChatPaneCovered, isCovered)
                        if isCovered {
                            SettingsPaneView(pane: settingsPane)
                        }
                    }
                }
            }
            .ignoresSafeArea(.container, edges: titlebarRoom > 0 ? .top : [])
            .environment(\.chatPane, isWide ? pane : nil)
            .environment(\.settingsPane, isWide ? settingsPane : nil)
            .environment(\.isWideWindow, isWide)
            .environment(\.titlebarLift, titlebarRoom)
            .environment(\.chatSearchRequests, searchRequests)
            .environment(\.stepChat, isWide ? stepChat : nil)
            .xmppLinkAlerts(appEnv.links)
            .onChange(of: isWide && pane.showsInfo, initial: true) { _, isOpen in
                Self.fitMacWindow(toInfo: isOpen)
            }
            // The lock or the welcome in its place: the window's least
            // width let down with the panel.
            .onDisappear {
                Self.fitMacWindow(toInfo: false)
            }
            // The drawer is for the chat it was opened over.
            // a chat opened from the settings tab goes to the chats tab: settings own the pane
            .onChange(of: pane.chat.map(ObjectIdentifier.init)) { _, chat in
                if !infoFits { pane.closeInfo() }
                if chat != nil, selectedTab == .settings { selectedTab = .chats }
            }
            // The menu bar's Settings, New Chat, Search Chats, and Next and
            // Previous Chat while the list and the chat are side by side
            // (MainCommands).
            .focusedSceneValue(\.mainActions, MainActions(
                showSettings: { selectedTab = .settings },
                newChat: { selectedTab = .contacts },
                searchChats: {
                    selectedTab = .chats
                    searchRequests += 1
                },
                stepChat: isWide ? stepChat : nil
            ))
        }
        .sharedSheet(isPresented: $showsFolders) {
            ChatFoldersList(viewModel: models.chats)
        }
        // The list and the calls follow their events from the first draw
        // on: both badges count while another tab is up.
        .task {
            // A chat opened from elsewhere finds its row in the list's.
            appEnv.heldChatRow = { [weak chats = models.chats] owner, jid in
                chats?.entry(owner: owner, jid: jid)
            }
            appEnv.heldLiveSecrets = { [weak chats = models.chats] in chats?.liveSecrets ?? [] }
            await models.chats.activate()
        }
        .task {
            await models.calls.activate()
        }
        .task {
            await appEnv.askFolderSync()
        }
        .onReceive(models.chats.$unreadByThread.combineLatest(models.chats.$hasLoaded)) { byThread, hasLoaded in
            if hasLoaded {
                appEnv.showUnread(byThread)
            }
        }
        // the extension and the read push write the badge too: back in front, it is the list's again
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if models.chats.hasLoaded {
                appEnv.showUnread(models.chats.unreadByThread)
            }
        }
        .onReceive(models.chats.$hasMenuBarUnread.removeDuplicates().dropFirst()) { value in
            appEnv.menuBar.setUnread(value)
        }
        .task(id: selectedTab) {
            if selectedTab == .contacts {
                await models.contacts.activate()
            }
        }
        .onChange(of: selectedTab) { old, _ in
            if old == .contacts {
                models.contacts.deactivate()
            }
        }
        // The messages opened again after a stay away, the screens kept:
        // the lists read again what came meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: .appMessagesReopened)) { _ in
            Task {
                await models.chats.refresh()
            }
            Task {
                await models.calls.refresh()
            }
            Task {
                await models.contacts.refresh()
            }
        }
        .onReceive(appEnv.$accountsRevision.removeDuplicates().dropFirst()) { _ in
            settingsPane.forget(accountsBut: appEnv.accounts.map(\.bareJID))
            pane.closeUnlessEnabled(in: appEnv.accounts)
            Task {
                await models.chats.accountsDidChange()
            }
            Task {
                await models.contacts.accountsDidChange()
            }
            Task {
                await models.calls.accountsDidChange()
            }
        }
    }
}

extension MainScreen {
    private func reselect(_ tab: MainTab) {
        listTopRequests[tab, default: 0] &+= 1
    }

    /// the Chats tab held: a folder picked brings the chats up with it
    private func chatsMenu(_ folders: [ChatListFolder], active: String) -> [KitMenuEntry] {
        ChatFolderMenu.entries(folders, active: active, unread: models.chats.unreadCount, onSelect: { id in
            selectedTab = .chats
            models.chats.openFolder(id)
        }, onEdit: { showsFolders = true })
    }

    /// The chat `delta` rows from the one in the pane opened there, as a
    /// click on its row opens it: the composer
    /// takes the keys as it does then (`chatAutofocus`). The chats' tab is
    /// brought up, so the row marked open is in sight.
    private func stepChat(_ delta: Int) {
        // Not under a sheet, a modal or the call: a chat opened behind one
        // would take down what it hangs on (the chat's Esc has the same guard).
        guard !ChatScreen.isWindowCovered else { return }
        let current = pane.chat.map { (owner: $0.owner, chat: $0.chatJID) }
        guard let item = ChatsListViewModel.step(models.chats.listedItems, from: current, by: delta),
              let peer = item.peer
        else { return }
        selectedTab = .chats
        guard !pane.isShowing(item) else { return }
        pane.show(ChatViewModel(
            appEnv: appEnv,
            owner: item.owner,
            peer: peer,
            entry: item.entry,
            displayName: item.displayName
        ))
    }

    /// The size a Mac's window is first opened at: room for the rail, the
    /// list and the chat side by side.
    static let firstMacWindowSize = CGSize(width: 1100, height: 720)

    /// A Mac opens the app's window at the size of an iPad in portrait,
    /// under the two panes' line once its title bar is taken.
    /// The first window is made wide enough for both (its least size raised
    /// for a moment, then let down to a phone's); the size the reader gives
    /// it after is the system's to keep.
    static func widenFirstMacWindow() {
        let key = "MainScreen.didWidenFirstMacWindow"
        guard ProcessInfo.processInfo.isMacCatalystApp, !UserDefaults.standard.bool(forKey: key),
              let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first,
              let restrictions = scene.sizeRestrictions
        else { return }
        UserDefaults.standard.set(true, forKey: key)
        let least = restrictions.minimumSize
        restrictions.minimumSize = firstMacWindowSize
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            restrictions.minimumSize = least
        }
    }

    static let infoWindowWidth = railWidth + listWidth + chatMinimumWidth + infoWidth + 3
    private static var macWindowLeastWidth: CGFloat?

    static func fitMacWindow(toInfo isOpen: Bool) {
        guard ProcessInfo.processInfo.isMacCatalystApp,
              let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first,
              let restrictions = scene.sizeRestrictions
        else { return }
        if isOpen {
            // A screen too narrow for the window keeps the drawer, rather
            // than a window made wider than the screen; so does a window in
            // full screen, which cannot widen (its half of a Split View
            // would be pushed out of it).
            guard restrictions.minimumSize.width < infoWindowWidth,
                  scene.screen.bounds.width >= infoWindowWidth,
                  !isFullScreen(scene)
            else { return }
            macWindowLeastWidth = macWindowLeastWidth ?? restrictions.minimumSize.width
            restrictions.minimumSize.width = infoWindowWidth
        } else if let least = macWindowLeastWidth {
            macWindowLeastWidth = nil
            restrictions.minimumSize.width = least
        }
    }

    private static func isFullScreen(_ scene: UIWindowScene) -> Bool {
        #if targetEnvironment(macCatalyst)
            scene.isFullScreen
        #else
            false
        #endif
    }
}
