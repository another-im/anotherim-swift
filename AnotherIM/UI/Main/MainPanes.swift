import SwiftfulRouting
import SwiftUI

/// The rule between the wide window's panes.
struct PaneSeparator: View {
    var body: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(width: SharedStyle.Size.hairline)
            .ignoresSafeArea()
    }
}

/// The right-hand pane: the open chat, with its own stack for what it
/// pushes (a room's encryption page), or the ground and a word while
/// no chat is open. Another chat opened replaces the stack.
struct ChatPaneView: View {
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
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @State var chat: ChatViewModel

    var body: some View {
        ChatScreen(viewModel: chat)
            .id(ObjectIdentifier(chat))
            .environment(\.replaceChat) { chat = $0 }
            .onChange(of: env.accountsRevision) {
                if !ChatPane.isOpenable(chat, among: env.accounts) { router.dismissScreenStack() }
            }
    }
}

/// The info panel where the window has no room for it beside the chat:
/// laid over the chat's right side, ruled off and shadowed, as a drawer.
/// Every page about the open chat goes to the window's right, wide or
/// not, rather than to a card in the middle of it.
struct InfoDrawer: View {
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
struct ChatInfoPaneView: View {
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
                RoomMembersScreen(room: room, onMention: { chat.mention($0) })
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
        } else if let room = chat.privateRoom {
            // a private message's info is the member card js shows for it ("Room member")
            RoomMemberCard(room: room, nick: chat.privateNick, offersPrivateMessage: false)
        } else if chat.isSelfChat, let account = env.accounts.first(where: { $0.bareJID == chat.owner }) {
            AccountSettingsScreen(viewModel: AccountSettingsViewModel(appEnv: env, account: account))
        } else {
            ContactInfoScreen(viewModel: .init(appEnv: env, owner: chat.owner, peerJID: chat.peer), messages: { chat.messages })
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
    /// counted up each time the open chat's row is tapped again: the chat goes to its latest messages
    private(set) var latestRequests = 0

    /// The chat put in the pane. The same chat opened again keeps the one
    /// there, its place in the history with it, unless it is to land on a
    /// message. The pane holds the chat it shows open (`holdInPane`), so a
    /// window made narrow and wide again finds it as it was.
    func show(_ chat: ChatViewModel) {
        if isShowing(chat), chat.landingTimestamp == 0 {
            return
        }
        guard chat !== self.chat else { return }
        let going = self.chat
        chat.holdInPane()
        self.chat = chat
        going?.releaseFromPane()
    }

    func close() {
        let going = chat
        chat = nil
        going?.releaseFromPane()
    }

    /// the panel open over the chat
    var showsInfo: Bool {
        isInfoOpen && chat != nil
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

    func requestLatest() {
        latestRequests &+= 1
    }

    func isShowing(owner: BareJID, peer: BareJID) -> Bool {
        chat?.owner == owner && chat?.peer == peer && chat?.isPrivateInRoom == false
    }

    /// a room's private message is told from its room, whose bare jid is its `peer` too, by its chat
    private func isShowing(_ other: ChatViewModel) -> Bool {
        guard let chat, chat.isPrivateInRoom || other.isPrivateInRoom else { return isShowing(owner: other.owner, peer: other.peer) }
        return chat.owner == other.owner && chat.chatJID == other.chatJID
    }

    /// whether `item` is the row of the chat shown; a room's private message's has no `peer`
    func isShowing(_ item: ChatListItem) -> Bool {
        if item.entry.isPrivateInRoom { return chat?.owner == item.owner && chat?.chatJID == item.entry.jid }
        return item.peer.map { isShowing(owner: item.owner, peer: $0) } ?? false
    }

    /// The chat closed when its account is switched off or removed, as the
    /// list drops its rows then.
    func closeUnlessEnabled(in accounts: [AccountRecord]) {
        if let chat, !Self.isOpenable(chat, among: accounts) { close() }
    }

    static func isOpenable(_ chat: ChatViewModel, among accounts: [AccountRecord]) -> Bool {
        accounts.contains { $0.bareJID == chat.owner && $0.enabled }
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
    /// (`scrollsToTop(on:)`).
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
    /// thrown away (`ChatPane.show` keeps the one there).
    @MainActor
    func showChat(in pane: ChatPane?, owner: BareJID, peer: BareJID, _ chat: @escaping @autoclosure () -> ChatViewModel) {
        // the open chat tapped again goes to its latest messages (style guide 4в2)
        if let pane, pane.isShowing(owner: owner, peer: peer) { return pane.requestLatest() }
        showChat(in: pane, chat())
    }
}
