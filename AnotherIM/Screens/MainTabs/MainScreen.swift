import SwiftfulRouting
import SwiftUI

/// The window. Below `wideWidth` -- a phone, a narrow Mac or iPad window --
/// there is room for one pane: the tabs on the system's bar, a chat pushed
/// over them. A wide one is laid out as Telegram for macOS lays out its
/// window: a rail of the chat folders and the other tabs, the selected tab's
/// list, the open chat, and the chat's info as a panel at the right.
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
    @StateObject private var contactsViewModel: ContactsListViewModel
    @StateObject private var chatsListViewModel: ChatsListViewModel
    @StateObject private var callsListViewModel: CallsListViewModel
    @StateObject private var settingsViewModel: SettingsViewModel
    @State private var selectedTab: MainTab = .chats
    @State private var pane = ChatPane()
    @State private var settingsPane = SettingsPane()
    /// ⌘F's so far (`MainCommands`), for the chat list's search field.
    @State private var searchRequests = 0
    /// The rail's or the tab bar's selected item clicked again so far, per tab, for its list (`listTopRequests`).
    @State private var listTopRequests: [MainTab: Int] = [:]

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
        _contactsViewModel = StateObject(wrappedValue: ContactsListViewModel(appEnv: appEnv))
        _chatsListViewModel = StateObject(wrappedValue: ChatsListViewModel(appEnv: appEnv))
        _callsListViewModel = StateObject(wrappedValue: CallsListViewModel(appEnv: appEnv))
        _settingsViewModel = StateObject(wrappedValue: SettingsViewModel(appEnv: appEnv))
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
            // (MacWindowChrome). A narrow window keeps its panes below.
            let titlebarRoom = isWide && MacWindowChrome.drawsUnderTitlebar ? geometry.safeAreaInsets.top : 0
            HStack(spacing: 0) {
                if isWide {
                    MainRail(
                        selectedTab: $selectedTab,
                        chats: chatsListViewModel,
                        calls: callsListViewModel,
                        topRoom: titlebarRoom,
                        onReselect: { tab in listTopRequests[tab, default: 0] &+= 1 }
                    )
                    .frame(width: Self.railWidth)
                    PaneSeparator()
                }
                RouterView { _ in
                    MainTabScreen(
                        selectedTab: $selectedTab,
                        contacts: contactsViewModel,
                        chats: chatsListViewModel,
                        calls: callsListViewModel,
                        settings: settingsViewModel,
                        listTopRequests: listTopRequests,
                        onReselect: { tab in listTopRequests[tab, default: 0] &+= 1 }
                    )
                    .xmppLinks(.main)
                }
                // The tabs drawn as on a phone, their bar at the bottom of
                // the column, not the iPad's bar over the window's top.
                .environment(\.horizontalSizeClass, .compact)
                .environment(\.listColumnBarBackground, isWide ? .color(SharedStyle.Colors.Background.light) : nil)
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
                                    if !infoFits, pane.isInfoOpen, pane.chat != nil {
                                        InfoDrawer(pane: pane)
                                    }
                                }
                            if infoFits, pane.isInfoOpen, pane.chat != nil {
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
            .onChange(of: isWide && pane.isInfoOpen && pane.chat != nil, initial: true) { _, isOpen in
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
        // The list and the calls follow their events from the first draw
        // on: both badges count while another tab is up.
        .task {
            // A chat opened from elsewhere finds its row in the list's.
            appEnv.heldChatRow = { [weak chats = chatsListViewModel] owner, jid in
                chats?.entry(owner: owner, jid: jid)
            }
            await chatsListViewModel.activate()
        }
        .task {
            await callsListViewModel.activate()
        }
        .onChange(of: chatsListViewModel.hasLoaded ? chatsListViewModel.unreadByThread : nil) { _, byThread in
            if let byThread {
                appEnv.showUnread(byThread)
            }
        }
        .onChange(of: chatsListViewModel.hasMenuBarUnread) { _, value in
            appEnv.menuBar.setUnread(value)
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
            settingsPane.forget(accountsBut: appEnv.accounts.map(\.bareJID))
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

extension MainScreen {
    /// The chat `delta` rows from the one in the pane opened there, as a
    /// click on its row opens it (`ChatListRow.openChat`): the composer
    /// takes the keys as it does then (`chatAutofocus`). The chats' tab is
    /// brought up, so the row marked open is in sight.
    private func stepChat(_ delta: Int) {
        // Not under a sheet, a modal or the call: a chat opened behind one
        // would take down what it hangs on (the chat's Esc has the same guard).
        guard !ChatScreen.isWindowCovered else { return }
        let current = pane.chat.map { (owner: $0.owner, peer: $0.peer) }
        guard let item = ChatsListViewModel.step(chatsListViewModel.listedItems, from: current, by: delta),
              let peer = item.peer
        else { return }
        selectedTab = .chats
        guard !pane.isShowing(owner: item.owner, peer: peer) else { return }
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

/// The rule between the wide window's panes.
private struct PaneSeparator: View {
    var body: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(width: 1)
            .ignoresSafeArea()
    }
}

/// The right-hand pane: the open chat, with its own stack for what it
/// pushes (a room's encryption page), or the ground and a word while
/// no chat is open. Another chat opened replaces the stack.
private struct ChatPaneView: View {
    let pane: ChatPane

    var body: some View {
        RouterView { _ in
            if let chat = pane.chat {
                ChatScreen(viewModel: chat)
                    .environment(\.isChatPaneRoot, true)
            } else {
                Text(String(localized: "Main.pane.empty", defaultValue: "Choose a chat to start messaging"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SharedStyle.Colors.Background.light)
            }
        }
        .id(pane.chat.map(ObjectIdentifier.init))
    }
}

/// A pushed chat that another can take the place of (the same chat on another account, ChatSendAs.swift):
/// back then leaves both, where a second push left the first under it.
private struct PushedChat: View {
    @State var chat: ChatViewModel

    var body: some View {
        ChatScreen(viewModel: chat)
            .id(ObjectIdentifier(chat))
            .environment(\.replaceChat) { chat = $0 }
    }
}

/// The info panel where the window has no room for it beside the chat:
/// laid over the chat's right side, ruled off and shadowed, as a drawer.
/// Every page about the open chat goes to the window's right, wide or
/// not, rather than to a card in the middle of it.
private struct InfoDrawer: View {
    let pane: ChatPane

    var body: some View {
        HStack(spacing: 0) {
            PaneSeparator()
            ChatInfoPaneView(pane: pane)
        }
        .frame(width: MainScreen.infoWidth + 1)
        .shadow(color: .black.opacity(0.15), radius: 16, x: -4, y: 0)
    }
}

/// The panel at the window's right, as Telegram for macOS opens it from a
/// chat's header: the contact's page, the group's info, or the account's
/// for the chat with ourselves, with its own stack for what they open --
/// a group's members among them, asked for from the chat's menu too. The
/// OMEMO keys open over the window, not in here (`showEncryption`).
private struct ChatInfoPaneView: View {
    @EnvironmentObject private var env: AppEnvironment
    let pane: ChatPane

    var body: some View {
        RouterView { router in
            if let chat = pane.chat {
                ChatInfoPage(chat: chat, env: env)
                    .environment(\.isInfoPanelRoot, true)
                    .onAppear { showAsked(chat, on: router) }
                    .onChange(of: pane.asked) { showAsked(chat, on: router) }
            }
        }
        .id(pane.chat.map(ObjectIdentifier.init))
    }

    /// The page the chat asked the panel for, pushed over its info.
    private func showAsked(_ chat: ChatViewModel, on router: AnyRouter) {
        guard let asked = pane.asked else { return }
        pane.asked = nil
        switch asked {
        case .members:
            guard let room = chat.room else { return }
            router.showScreen(.push) { [env] _ in
                RoomMembersScreen(room: room, env: env, onMention: { chat.mention($0) })
            }
        }
    }
}

/// A chat's info page, wherever it is shown: in the wide window's panel
/// where it fits beside the chat, else in the modal (`SharedModal`).
struct ChatInfoPage: View {
    let chat: ChatViewModel
    let env: AppEnvironment
    /// A nick picked on the members page, for the chat's composer.
    var onMention: ((String) -> Void)?

    var body: some View {
        if let room = chat.room {
            RoomInfoScreen(room: room, onMention: onMention ?? { chat.mention($0) })
        } else if chat.isSelfChat, let account = env.accounts.first(where: { $0.bareJID == chat.owner }) {
            AccountSettingsScreen(viewModel: AccountSettingsViewModel(appEnv: env, account: account))
        } else {
            ContactInfoScreen(viewModel: .init(appEnv: env, owner: chat.owner, peerJID: chat.peer))
        }
    }
}

/// The chat open in the wide window's pane (`MainScreen`), and whether its
/// info panel is open beside it.
@MainActor
@Observable
final class ChatPane {
    private(set) var chat: ChatViewModel?
    /// Kept from chat to chat, as Telegram for macOS keeps its panel open.
    private(set) var isInfoOpen = false

    /// Asked of the chat in the pane: go to its latest messages (`showLatest`).
    private(set) var latestRequests = 0

    /// The chat put in the pane. The same chat opened again keeps the one
    /// there and goes to its latest messages, unless it is to land on a
    /// message. The pane holds the chat it shows open (`holdInPane`), so a
    /// window made narrow and wide again finds it as it was.
    func show(_ chat: ChatViewModel) {
        if isShowing(owner: chat.owner, peer: chat.peer), chat.landingTimestamp == 0 {
            showLatest()
            return
        }
        guard chat !== self.chat else { return }
        let going = self.chat
        chat.holdInPane()
        self.chat = chat
        going?.releaseFromPane()
    }

    /// The open chat clicked again in a list: down to its latest messages.
    func showLatest() {
        latestRequests &+= 1
    }

    func close() {
        let going = chat
        chat = nil
        going?.releaseFromPane()
    }

    func toggleInfo() {
        isInfoOpen.toggle()
    }

    func closeInfo() {
        isInfoOpen = false
    }

    /// A page over the panel's info: the group's members.
    enum Asked {
        case members
    }

    /// Set to open a page in the panel; the panel unsets it.
    var asked: Asked?

    /// The members in the panel, opened for them (the chat's menu).
    func showMembers() {
        isInfoOpen = true
        asked = .members
    }

    func isShowing(owner: BareJID, peer: BareJID) -> Bool {
        chat?.owner == owner && chat?.peer == peer
    }
}

extension EnvironmentValues {
    /// The wide window's chat pane; nil while chats are pushed (a phone, a
    /// narrow window).
    @Entry var chatPane: ChatPane?
    /// Set on the chat at the root of the pane: it has no way back, and a
    /// room forgotten there empties the pane.
    @Entry var isChatPaneRoot = false
    /// The settings stand over the pane: the chat in it is not read.
    @Entry var isChatPaneCovered = false
    /// The window is laid out in panes (`MainScreen`): the screens take the
    /// look of Telegram for macOS's -- their titles at the leading edge, bare
    /// buttons, a search field over the list, the folders in the rail.
    @Entry var isWideWindow = false
    /// The rail's or the tab bar's selected item clicked again so far: the list shown sent back to its top
    /// (`scrollsToTopOnReselect`).
    @Entry var listTopRequests = 0
    /// Set on the page at the root of the info panel: it closes the panel
    /// where a pushed page would go back.
    @Entry var isInfoPanelRoot = false
    /// The Mac's title bar over the wide window's panes: their bars are
    /// drawn up by it, level with the traffic lights. Not for a modal's page
    /// (`sharedModal`) or a page presented over the window
    /// (`sharedTopBarOverWindow`).
    @Entry var titlebarLift: CGFloat = 0
}

extension AnyRouter {
    /// A chat opened from anywhere: into the pane of a wide window, else
    /// pushed. The model is made once, when it is shown.
    @MainActor
    func showChat(in pane: ChatPane?, _ chat: @escaping @autoclosure () -> ChatViewModel) {
        if let pane {
            pane.show(chat())
        } else {
            showScreen(.push) { _ in
                PushedChat(chat: chat())
            }
        }
    }

    /// The same, for a caller that knows the chat before its model: the
    /// chat already in the pane is kept without a model made for it and
    /// thrown away (`ChatPane.show` keeps the one there, sent to its latest).
    @MainActor
    func showChat(in pane: ChatPane?, owner: BareJID, peer: BareJID, _ chat: @escaping @autoclosure () -> ChatViewModel) {
        if let pane, pane.isShowing(owner: owner, peer: peer) {
            pane.showLatest()
            return
        }
        showChat(in: pane, chat())
    }
}
