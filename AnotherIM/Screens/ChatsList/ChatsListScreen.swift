import SwiftfulRouting
import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.chatSearchRequests) private var searchRequests
    @Environment(\.listTopRequests) private var listTopRequests
    @ObservedObject private var viewModel: ChatsListViewModel
    private let onNewChat: () -> Void
    @State private var showsNewGroup = false
    @State private var showsJoinGroup = false
    @State private var showsInvite = false
    @State private var showsMuc2Join = false
    /// The row whose swipe is open on its buttons, and on which side: one at a time.
    @State private var swipedRow: ChatListSwipe.Open?
    /// The open folder's capsule or the tab tapped again so far: the list sent back to its top.
    @State private var topRequests = 0

    init(viewModel: ChatsListViewModel, onNewChat: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onNewChat = onNewChat
    }

    var body: some View {
        Group {
            if isWideWindow {
                wideList
            } else {
                phoneList
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sheet(isPresented: $showsNewGroup) {
            NewGroupSheet(onCreated: openRoom)
                .environmentObject(env)
        }
        .sheet(isPresented: $showsJoinGroup) {
            JoinRoomSheet(onJoined: openRoom)
                .environmentObject(env)
        }
        .sheet(isPresented: $showsInvite) {
            InviteContactSheet(env: env)
        }
        .sheet(isPresented: $showsMuc2Join) {
            Muc2JoinSheet(store: env.muc2, onJoined: openMuc2Room)
                .environmentObject(env)
        }
        .onAppear(perform: handRowsToMuc2)
        .onChange(of: viewModel.workspaceEditRequest, initial: true) { _, request in
            guard let request else { return }
            viewModel.workspaceEditRequest = nil
            switch request {
            case .new: editWorkspace(nil)
            case let .edit(workspace): editWorkspace(workspace)
            }
        }
        .onChange(of: viewModel.chats) { _, _ in handRowsToMuc2() }
    }

    /// The phone's list: the search revealed by pulling it down, the title
    /// over it with the folders under.
    private var phoneList: some View {
        SharedRevealScrollView(
            revealHeight: SharedStyle.SearchBar.height,
            canKeepRevealPresented: {
                !viewModel.searchString.isEmpty
            },
            reveal: {
                SharedSearchBar(text: $viewModel.searchString, focusRequest: searchRequests)
            },
            content: {
                listContent
            }
        )
        .chatListTabSwipe(
            tabs: viewModel.folders.map(\.id),
            activeID: viewModel.activeFolderID,
            isEnabled: viewModel.hasAnyChats && viewModel.searchString.isEmpty && swipedRow == nil,
            onSelect: selectSwipedTab
        ) { folder in
            neighborList(folder)
        }
        .scrollsToTop(on: topRequests)
        .onChange(of: listTopRequests) { topRequests &+= 1 }
        .onScrollPhaseChange(closeSwipeOnScroll)
        .refreshable {
            await viewModel.refresh()
        }
        .sharedTopBar(
            leads: false,
            identity: {
                workspaceTitle
            },
            trailing: {
                newChatMenu
            },
            expandable: { _ in
                // The folders while there is a list to sort and no search over it.
                if viewModel.hasAnyChats, viewModel.searchString.isEmpty {
                    folderBar
                }
            }
        )
    }

    /// A room just made or joined: straight into its chat.
    private func openRoom(owner: BareJID, room: BareJID) {
        router.showChat(in: chatPane, owner: owner, peer: room, ChatViewModel(
            appEnv: env,
            owner: owner,
            peer: room,
            entry: viewModel.entry(owner: owner, jid: RoomAddress.chat(room.rawValue)),
            isRoom: true
        ))
    }

    private var topBarSubtitle: String? {
        if viewModel.loadError != nil {
            return String(localized: .chatsListErrorRefreshFailed)
        }
        return viewModel.isSynchronizing ? String(localized: .chatsListSyncing) : nil
    }

    private var chatsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.chats.keys.sorted(), id: \.self) { owner in
                if viewModel.chats.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }
                if viewModel.searchString.isEmpty {
                    BlockedStrangersCard(
                        avatars: env.avatars,
                        account: owner,
                        senders: viewModel.blockedStrangers.rows(owner),
                        name: { viewModel.strangerName($0, owner: owner) },
                        onDismiss: { viewModel.dismissStranger($0, owner: owner) },
                        onAdd: { addStranger($0, owner: owner) }
                    )
                }
                // A MUC2 room one row, its page on a tap (Muc2ListRows.swift).
                Muc2GroupedRows(
                    store: env.muc2,
                    avatars: env.avatars,
                    owner: owner,
                    items: viewModel.chats[owner] ?? [],
                    grouping: viewModel.searchString.isEmpty,
                    onOpenRoom: openMuc2Room
                ) { item in
                    chatRow(item, live: true)
                }
            }
            if !viewModel.messageHits.isEmpty {
                SharedSectionTitle(text: String(localized: "ChatsList.search.messages", defaultValue: "Messages"))
                ForEach(viewModel.messageHits) { hit in
                    let chat = viewModel.chat(of: hit)
                    let isRoom = chat.entry?.isRoom ?? hit.chatJID.hasSuffix(RoomAddress.joinSuffix)
                    ChatListMessageHitRow(
                        avatars: env.avatars,
                        hit: hit,
                        chatName: chat.name,
                        isRoom: isRoom,
                        query: viewModel.searchString,
                        onOpen: { open(hit, entry: chat.entry, name: chat.name, isRoom: isRoom) }
                    )
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }

    /// A found message: its chat, landed on the message.
    private func open(_ hit: ChatListMessageHit, entry: ChatEntry?, name: String, isRoom: Bool) {
        guard let peer = try? BareJID(ChatEntry.stripJoin(hit.chatJID)) else { return }
        let chat = ChatViewModel(appEnv: env, owner: hit.owner, peer: peer, entry: entry, displayName: name, isRoom: isRoom)
        chat.landingTimestamp = hit.message.timestamp
        router.showChat(in: chatPane, chat)
    }

    /// The row's close, from its menu or its swipe (web's `closeEntry`):
    /// a room we are in is left and closed once confirmed; anything else
    /// closes at once.
    private func close(_ item: ChatListItem) {
        if item.closeLeavesRoom {
            confirmLeave(item)
        } else {
            Task { await viewModel.close(item) }
        }
    }

    /// Leaving a group from its row (web's "Leave and close…"): confirmed.
    private func confirmLeave(_ item: ChatListItem) {
        let room = viewModel.displayName(for: item)
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.leaveAndClose.title", defaultValue: "Leave and close \(room)?"),
            subtitle: String(
                localized: "ChatsList.leaveAndClose.message",
                defaultValue: "You leave the group and the chat leaves your list. The history and the bookmark stay, so you can join again"
            )
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.leaveRoom(item) }
            } label: {
                Text(String(localized: "ChatsList.leaveAndClose.confirm", defaultValue: "Leave and close"))
            }
        }
    }

    /// NOTIFY.md §4: Block is confirmed.
    private func confirmBlock(_ item: ChatListItem) {
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.actions.block"),
            subtitle: String(localized: "ChatsList.block.message", defaultValue: "The server will refuse messages and calls from this contact")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.block(item) }
            } label: {
                Text(String(localized: "ChatsList.actions.block"))
            }
        }
    }

    private var emptyChatsView: some View {
        ContentUnavailableView {
            Label(String(localized: .chatsListEmptyTitle), systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text(String(localized: .chatsListEmptySubtitle))
        } actions: {
            Button(String(localized: .chatsListNewChat), action: onNewChat)
                .buttonStyle(.borderedProminent)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    /// A folder with nothing in it now (Unread once all is read), with the way back to every chat.
    private func emptyFolderView(_ folder: String) -> some View {
        ContentUnavailableView {
            Label(
                folder == ChatListFolder.unreadID
                    ? String(localized: "ChatsList.folder.empty.unreadTitle", defaultValue: "All caught up")
                    : String(localized: "ChatsList.folder.empty.title", defaultValue: "No chats here"),
                systemImage: folder == ChatListFolder.unreadID ? "checkmark.message" : "tray"
            )
        } description: {
            Text(
                folder == ChatListFolder.unreadID
                    ? String(localized: "ChatsList.folder.empty.unreadSubtitle", defaultValue: "There are no unread messages")
                    : String(localized: "ChatsList.folder.empty.subtitle", defaultValue: "No chat is in this folder right now")
            )
        } actions: {
            Button(String(localized: "ChatsList.folder.showAll", defaultValue: "Show all chats")) {
                viewModel.selectFolder(ChatListFolder.allID)
            }
            .buttonStyle(.bordered)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var emptySearchResultsView: some View {
        ContentUnavailableView {
            Label(String(localized: .chatsListSearchEmptyTitle), systemImage: "magnifyingglass")
        } description: {
            Text(String(localized: .chatsListSearchEmptySubtitle))
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label(String(localized: .chatsListErrorTitle), systemImage: "exclamationmark.triangle")
        } description: {
            Text(viewModel.loadError ?? String(localized: .chatsListErrorSubtitle))
        } actions: {
            Button(String(localized: .globalRetry)) {
                Task {
                    await viewModel.refresh()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }
}

// MARK: - The wide window's list, and what both lists share
private extension ChatsListScreen {
    /// A MUC2 room's page, from its row in the list.
    func openMuc2Room(owner: BareJID, room: String) {
        router.showScreen(.push) { [env] _ in
            Muc2RoomScreen(env: env, owner: owner, room: room)
        }
    }

    /// The MUC2 store knows each room's channel rows from the list's.
    func handRowsToMuc2() {
        for (owner, items) in viewModel.chats {
            env.muc2.setRows(items.map(\.entry), owner: owner)
        }
    }

    /// The wide window's list: the title over the search field, as the
    /// other tabs have them, the tabs under it; the workspaces are in the rail (`MainRail`).
    var wideList: some View {
        ScrollView {
            listContent
        }
        .chatListTabSwipe(
            tabs: viewModel.folders.map(\.id),
            activeID: viewModel.activeFolderID,
            isEnabled: viewModel.hasAnyChats && viewModel.searchString.isEmpty && swipedRow == nil,
            onSelect: selectSwipedTab
        ) { folder in
            neighborList(folder)
        }
        .scrollsToTop(on: topRequests)
        .onChange(of: listTopRequests) { topRequests &+= 1 }
        .onScrollPhaseChange(closeSwipeOnScroll)
        .sharedTopBar(
            identity: {
                workspaceTitle
            },
            trailing: {
                newChatMenu
            },
            expandable: { _ in
                VStack(spacing: SharedStyle.Space.x8) {
                    SharedSearchBar(text: $viewModel.searchString, focusRequest: searchRequests)
                    if viewModel.hasAnyChats, viewModel.searchString.isEmpty {
                        folderBar
                    }
                }
            }
        )
    }

    func selectSwipedTab(_ id: String) {
        swipedRow = nil
        viewModel.selectFolder(id)
    }

    var folderBar: some View {
        ChatListFolderBar(
            folders: viewModel.folders,
            activeID: viewModel.activeFolderID,
            unreadCounts: viewModel.folderUnreadCounts,
            onSelect: { id in
                swipedRow = nil
                if id == viewModel.activeFolderID {
                    topRequests &+= 1
                } else {
                    viewModel.selectFolder(id)
                }
            }
        )
    }

    var workspaceTitle: some View {
        ChatListWorkspaceTitle(
            workspaces: viewModel.workspaces,
            activeID: viewModel.activeWorkspaceID,
            subtitle: topBarSubtitle,
            onSelect: { id in
                swipedRow = nil
                viewModel.selectWorkspace(id)
            },
            onNew: { editWorkspace(nil) },
            onEdit: { editWorkspace($0) }
        )
    }

    /// the workspace editor over the window; a workspace made is put in front
    func editWorkspace(_ workspace: ChatWorkspace?) {
        let model = ChatWorkspaceEditorModel(
            workspace: workspace,
            rosterGroups: viewModel.allRosterGroups,
            accounts: env.accounts.map(\.bareJID.rawValue),
            api: { [env] in try env.api() }
        )
        router.showModal { [viewModel] in
            ChatWorkspaceEditor(model: model) { id in
                if workspace == nil { viewModel.selectWorkspace(id) }
            }
        }
    }

    @ViewBuilder var listContent: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if viewModel.loadError != nil, !viewModel.hasAnyChats {
            errorView
        } else if !viewModel.hasVisibleRows, viewModel.messageHits.isEmpty {
            if !viewModel.searchString.isEmpty {
                emptySearchResultsView
            } else if viewModel.hasAnyChats {
                emptyFolderView(viewModel.activeFolderID)
            } else {
                emptyChatsView
            }
        } else {
            chatsView
        }
    }

    /// one chat's row; `live` false draws it for the tab beside the list while it is swiped, its own swipes off
    func chatRow(_ item: ChatListItem, live: Bool) -> some View {
        ChatListRow(
            avatars: env.avatars,
            item: item,
            draft: viewModel.draft(for: item),
            displayName: viewModel.displayName(for: item),
            isBlocked: viewModel.isBlocked(item),
            onMute: { choice in
                Task { await viewModel.mute(item, choice: choice) }
            },
            onUnmute: {
                Task { await viewModel.unmute(item) }
            },
            onNotify: { choice in
                Task { await viewModel.setNotify(item, choice) }
            },
            onPin: { pinned in
                Task { await viewModel.setPinned(item, pinned: pinned) }
            },
            onBlock: item.isSelfChat ? nil : {
                confirmBlock(item)
            },
            onUnblock: item.isSelfChat ? nil : {
                // Typed: inside the ternary the Task initialisers are ambiguous.
                Task<Void, Never> { await viewModel.unblock(item) }
            },
            onClose: item.isClosable ? { close(item) } : nil,
            onMarkRead: (item.entry.unread > 0 && item.entry.lastMessage != nil) || item.entry.markedUnread ? {
                Task<Void, Never> { await viewModel.markRead(item) }
            } : nil,
            onMarkUnread: item.entry.unread == 0 && !item.entry.markedUnread && !item.isSelfChat ? {
                Task<Void, Never> { await viewModel.markUnread(item) }
            } : nil,
            swipeOpenEdge: live && swipedRow?.rowID == item.id ? swipedRow?.edge : nil,
            isAnySwipeOpen: live && swipedRow != nil,
            // the mac's tabs go by the trackpad, so a mouse drag moves the row from anywhere
            swipesFromEdges: live && viewModel.searchString.isEmpty && !ProcessInfo.processInfo.isMacCatalystApp,
            onSwipeOpenChange: { edge in
                swipedRow = edge.map { ChatListSwipe.Open(rowID: item.id, edge: $0) }
            },
            onAcceptInvite: {
                Task { await viewModel.acceptRoomInvite(item) }
            },
            onDeclineInvite: {
                Task { await viewModel.declineRoomInvite(item) }
            }
        )
        // Drawn again only when what it draws changed (`ChatListRow.==`).
        .equatable()
    }

    /// enough rows of the tab beside to fill the tallest window while it is swiped in
    static let neighborRows = 30

    /// the tab beside the list while it is swiped: its rows as the list will draw them, nothing to touch
    func neighborList(_ folder: String) -> some View {
        let chats = viewModel.chatsShown(in: folder)
        return Group {
            if chats.isEmpty {
                emptyFolderView(folder)
                    .frame(maxHeight: .infinity)
            } else {
                neighborRows(chats)
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }

    /// at their own height, as the list's scroll view gives them: in a bounded stack a row's text column, pinned
    /// to the top with an unbounded height, would share the screen's height out among the rows
    func neighborRows(_ chats: [BareJID: [ChatListItem]]) -> some View {
        VStack(spacing: 0) {
            ForEach(chats.keys.sorted(), id: \.self) { owner in
                if chats.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }
                Muc2GroupedRows(
                    store: env.muc2,
                    avatars: env.avatars,
                    owner: owner,
                    items: Array((chats[owner] ?? []).prefix(Self.neighborRows)),
                    grouping: true,
                    onOpenRoom: { _, _ in },
                    row: { item in
                        chatRow(item, live: false)
                    }
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Scrolling the list shuts an open row.
    func closeSwipeOnScroll(_: ScrollPhase, _ phase: ScrollPhase) {
        guard swipedRow != nil, phase == .tracking || phase == .interacting else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { swipedRow = nil }
    }

    /// Add contact, its address filled in, for a stranger whose messages were dropped.
    private func addStranger(_ jid: BareJID, owner: BareJID) {
        let model = AddContactViewModel(appEnv: env)
        model.ownerCredentials = owner
        model.contactJID = jid.rawValue
        router.showScreen(.sheet) { _ in
            AddContactScreen(viewModel: model) { selfChat in
                router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: selfChat, peer: selfChat))
            }
        }
    }

    var newChatMenu: some View {
        Menu {
            Button(String(localized: .chatsListNewChat), systemImage: "person", action: onNewChat)
            Button(String(localized: "Rooms.new.title", defaultValue: "New group"), systemImage: "person.3") {
                showsNewGroup = true
            }
            Button(String(localized: "Rooms.join.title", defaultValue: "Join a group"), systemImage: "rectangle.portrait.and.arrow.forward") {
                showsJoinGroup = true
            }
            Button(String(localized: "Muc2.menu", defaultValue: "Room with channels…"), systemImage: "square.stack.3d.up") {
                showsMuc2Join = true
            }
            Button(String(localized: "Invite.menu", defaultValue: "Invite a contact…"), systemImage: "qrcode") {
                showsInvite = true
            }
        } label: {
            Image(systemName: "square.and.pencil")
                .font(SharedStyle.Fonts.glyph)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(width: SharedStyle.TopBar.actionsHeight, height: SharedStyle.TopBar.actionsHeight)
                .background {
                    // A bare glyph in the wide window, as its other buttons.
                    if !isWideWindow {
                        Circle()
                            .fill(SharedStyle.Colors.Background.light)
                            .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
                    }
                }
        }
        .accessibilityLabel(String(localized: .chatsListNewChat))
    }
}
