import SwiftfulRouting
import SwiftUI

/// The chat list on the kit: the own bar with the title, the new chat menu, the search field and the folders
/// as capsules under it (in the wide window the workspaces are the rail's), the rows, the messages a search found.
/// One subscriber, the list's model; every row is fed values and drawn again only when they change.
struct ChatsListScreen: View {
    @EnvironmentObject var env: AppEnvironment
    @Environment(\.router) var router
    @Environment(\.chatPane) var chatPane
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.chatSearchRequests) private var searchRequests
    @Environment(\.listTopRequests) private var listTopRequests
    @ObservedObject var viewModel: ChatsListViewModel
    let onNewChat: () -> Void
    @State var showsNewGroup = false
    @State var showsJoinGroup = false
    @State var showsMuc2 = false
    @State var showsInvite = false
    @State var workspaceEditor: ChatWorkspaceEditing?
    /// the row whose swipe is open on its buttons, and on which side: one at a time
    @State var swipedRow: KitSwipe.Open?
    /// the open folder tapped again so far
    @State private var folderTopRequests = 0
    /// the list stands at its start, for the Chats tab tapped again (`ChatListRetap`)
    @State private var isAtTop = true
    /// how far the phone's pulled search moves the list down, for the tab drawn beside it in a swipe
    @State private var revealShift: CGFloat = 0
    /// a tab the list slides to as a swipe would take it there
    @State private var pageGo: KitPageGo<String>?
    /// the row held for its menu
    @State private var rowMenu: ChatListRowMenuTarget?
    @State private var rowFrames = ChatListRowFrames()
    /// a row whose menu stays open where the row stands, for the pictures
    private let initialMenuRowID: String?

    private static let topID = "chats.top"
    private static let neighborTopID = "chats.neighbor.top"

    init(viewModel: ChatsListViewModel, onNewChat: @escaping () -> Void, initialMenuRowID: String? = nil) {
        self.viewModel = viewModel
        self.onNewChat = onNewChat
        self.initialMenuRowID = initialMenuRowID
    }

    var body: some View {
        ScrollViewReader { proxy in
            scroll {
                listStack {
                    listContent
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .kitPageSwipe(
                pages: viewModel.folders.map(\.id),
                selection: viewModel.activeFolderID,
                isEnabled: swipesTabs && swipedRow == nil,
                goTo: pageGo,
                onSelect: { viewModel.selectFolder($0) },
                neighbor: { folder in neighborList(folder) }
            )
            .onScrollPhaseChange(closeSwipeOnScroll)
            .refreshable {
                await viewModel.refresh()
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { _, top in
                isAtTop = top
            }
            .onChange(of: listTopRequests) { retap(proxy) }
            .onChange(of: folderTopRequests) { toTop(proxy) }
        }
        .background(SharedStyle.Colors.Background.light)
        .kitBar(
            background: isWideWindow ? .color(SharedStyle.Colors.Background.light) : .bar,
            titleLeads: isWideWindow,
            title: {
                ChatListTitle(title: title, subtitle: subtitle, workspace: activeWorkspace, workspaces: workspaceMenu)
            },
            trailing: {
                newChatMenu
            },
            strip: {
                strip
            }
        )
        .overlay { rowMenuOverlay }
        .sensoryFeedback(.impact(weight: .medium), trigger: rowMenu) { _, now in now != nil }
        .sheet(isPresented: $showsNewGroup) {
            NewGroupSheet(onCreated: openRoom)
                .environmentObject(env)
        }
        .sheet(isPresented: $showsJoinGroup) {
            RoomJoinSheet(onJoined: openRoom)
                .environmentObject(env)
        }
        .sheet(isPresented: $showsMuc2) {
            Muc2JoinSheet(store: env.muc2, onJoined: openMuc2Room)
                .environmentObject(env)
        }
        .sheet(isPresented: $showsInvite) {
            InviteContactSheet(env: env)
        }
        .sheet(item: $workspaceEditor) { editor in
            ChatWorkspaceEditor(model: editor.model) { id in viewModel.selectWorkspace(id) }
        }
        .onChange(of: viewModel.workspaceEditRequest, initial: true) { _, request in
            guard let request else { return }
            viewModel.workspaceEditRequest = nil
            switch request {
            case .new: editWorkspace(nil)
            case .edit(let workspace): editWorkspace(workspace)
            }
        }
    }

    // MARK: - Bar

    /// the workspace in front ("Chats" for everything)
    private var title: String {
        activeWorkspace.title
    }

    private var subtitle: String? {
        if viewModel.loadError != nil {
            return String(localized: .chatsListErrorRefreshFailed)
        }
        return viewModel.isSynchronizing ? String(localized: .chatsListSyncing) : nil
    }

    /// on the phone the search is hidden over the list until it is pulled down (owner's decision 7); in the wide
    /// window it stands in the bar
    @ViewBuilder
    private func scroll(@ViewBuilder _ content: @escaping () -> some View) -> some View {
        if isWideWindow {
            ScrollView(content: content)
        } else {
            KitRevealScroll(keeps: !viewModel.searchString.isEmpty, revealRequests: searchRequests, shift: $revealShift) {
                searchField
                    .background(SharedStyle.Colors.Background.light)
            } content: {
                content()
            }
        }
    }

    /// the scroll's column: the mark the list goes back to, then the list, a stack's own gap between; the tab drawn
    /// beside it in a swipe stands in the same column, so its rows land where the list draws them
    func listStack(marksTop: Bool = true, @ViewBuilder _ content: () -> some View) -> some View {
        VStack {
            Color.clear
                .frame(height: 0)
                .id(marksTop ? Self.topID : Self.neighborTopID)
            content()
        }
    }

    private var searchField: some View {
        KitSearchField(prompt: String(localized: .globalSearch), text: $viewModel.searchString, focusRequests: searchRequests)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x6)
    }

    /// the tabs under the bar are swiped through on the list (style guide 4в0)
    private var swipesTabs: Bool {
        viewModel.hasAnyChats && viewModel.searchString.isEmpty && viewModel.folders.count > 1
    }

    private var strip: some View {
        VStack(spacing: 0) {
            ChatListStorageStrip(notices: env.storageNotices)
            if isWideWindow {
                searchField
            }
            if viewModel.hasAnyChats, viewModel.searchString.isEmpty {
                KitTabs(
                    tabs: viewModel.folders.map { folder in
                        KitTabs.Tab(
                            id: folder.id,
                            title: folder.title,
                            unread: folder.id == ChatListFolder.allID ? 0 : UInt64(viewModel.folderUnreadCounts[folder.id] ?? 0)
                        )
                    },
                    selection: Binding(
                        get: { viewModel.activeFolderID },
                        set: { id in
                            swipedRow = nil
                            viewModel.selectFolder(id)
                        }
                    ),
                    onReselect: { _ in folderTopRequests += 1 }
                )
            }
        }
    }

    private var newChatMenu: some View {
        KitMenuButton(entries: { newChatEntries }, label: {
            KitBarGlyph(systemImage: "square.and.pencil")
        })
        .accessibilityLabel(String(localized: .chatsListNewChat))
    }

    var newChatEntries: [KitMenuEntry] {
        [
            .item(KitMenuItem(id: "new.chat", title: String(localized: .chatsListNewChat), systemImage: "person", action: onNewChat)),
            .item(KitMenuItem(id: "new.group", title: String(localized: "Rooms.new.title", defaultValue: "New group"), systemImage: "person.3") {
                showsNewGroup = true
            }),
            .item(KitMenuItem(id: "new.join", title: String(localized: "Rooms.join.title", defaultValue: "Join a group"), systemImage: "rectangle.portrait.and.arrow.forward") {
                showsJoinGroup = true
            }),
            .item(KitMenuItem(id: "new.muc2", title: String(localized: "Muc2.menu", defaultValue: "Room with channels…"), systemImage: "square.stack.3d.up") {
                showsMuc2 = true
            }),
            .item(KitMenuItem(id: "new.invite", title: String(localized: "Invite.menu", defaultValue: "Invite a contact…"), systemImage: "qrcode") {
                showsInvite = true
            })
        ]
    }

    // MARK: - List

    @ViewBuilder private var listContent: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if viewModel.loadError != nil, !viewModel.hasAnyChats {
            errorView
        } else if !viewModel.hasVisibleRows, viewModel.messageHits.isEmpty {
            if !viewModel.searchString.isEmpty {
                KitEmptyState(
                    title: String(localized: .chatsListSearchEmptyTitle),
                    systemImage: "magnifyingglass",
                    message: String(localized: .chatsListSearchEmptySubtitle)
                )
                .containerRelativeFrame([.horizontal, .vertical])
            } else if viewModel.hasAnyChats {
                emptyFolderView
            } else {
                emptyChatsView
            }
        } else {
            rows
        }
    }

    private var rows: some View {
        let openChat = chatPane?.chat.map { (owner: $0.owner, peer: $0.peer) }
        return LazyVStack(spacing: 0) {
            ForEach(viewModel.lines) { line in
                listLine(line, openChat: openChat, live: true)
            }
            if !viewModel.messageHits.isEmpty {
                sectionTitle(String(localized: "ChatsList.search.messages", defaultValue: "Messages"))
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
        .environment(\.kitSwipeEdgesOnly, swipesTabs)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.sectionTitle)
            .textCase(.uppercase)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.top, SharedStyle.Space.x16)
            .padding(.bottom, SharedStyle.Space.x6)
            .accessibilityAddTraits(.isHeader)
    }

    private func rowModel(_ item: ChatListItem, isLifted: Bool = false) -> ChatListRowModel {
        ChatListRowModel(item: item, isBlocked: viewModel.isBlocked(item), draft: viewModel.draft(for: item), isLifted: isLifted)
    }

    /// a tap while a swipe or the menu is open only shuts it; a hold lifts the row
    private func rowAction(_ action: ChatListRowAction, on item: ChatListItem) {
        switch action {
        case .tap where rowMenu != nil:
            break

        case .tap where swipedRow != nil:
            withAnimation(KitSwipe.settle) { swipedRow = nil }

        case .menu:
            showMenu(on: item)

        default:
            act(action, on: item)
        }
    }

    private func showMenu(on item: ChatListItem) {
        guard rowMenu == nil, let frame = rowFrames[item.id] else { return }
        withAnimation(KitSwipe.settle) { swipedRow = nil }
        rowMenu = ChatListRowMenuTarget(item: item, frame: frame)
    }

    @ViewBuilder private var rowMenuOverlay: some View {
        if let target = rowMenu {
            ChatListRowMenuOverlay(
                target: target,
                model: rowModel(target.item, isLifted: true),
                avatars: env.avatars,
                onAction: { act($0, on: target.item) },
                onDismiss: { rowMenu = nil }
            )
        }
    }

    /// the Chats tab, or the rail's workspace in front, tapped again: the list to its start, and from there to the
    /// first tab
    private func retap(_ proxy: ScrollViewProxy) {
        let first = ChatListRetap.firstFolder(viewModel.folders.map(\.id), hasAnyChats: viewModel.hasAnyChats, search: viewModel.searchString)
        switch ChatListRetap.step(isAtTop: isAtTop, activeFolder: viewModel.activeFolderID, firstFolder: first) {
        case .toTop:
            toTop(proxy)

        case .firstTab(let id):
            swipedRow = nil
            pageGo = KitPageGo(page: id, serial: (pageGo?.serial ?? 0) + 1)
        }
    }

    private func toTop(_ proxy: ScrollViewProxy) {
        swipedRow = nil
        withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.topID, anchor: .top) }
    }

    /// scrolling the list shuts an open row
    private func closeSwipeOnScroll(_: ScrollPhase, _ phase: ScrollPhase) {
        guard swipedRow != nil, phase == .tracking || phase == .interacting else { return }
        withAnimation(KitSwipe.settle) { swipedRow = nil }
    }
}

private extension ChatsListScreen {
    /// one line of the list; `live` false draws it for the tab beside the list while it is swiped, nothing to touch
    @ViewBuilder
    func listLine(_ line: ChatListLine, openChat: (owner: BareJID, peer: BareJID)?, live: Bool) -> some View {
        switch line {
        case .account(let owner):
            sectionTitle(owner.rawValue)

        case .stranger(let owner, let jid):
            ChatListStrangerNotice(
                name: viewModel.strangerName(jid, owner: owner),
                onAdd: { ChatCardActions.chat(router: router, chatPane: chatPane, env: env, owner: owner).addContact(jid.rawValue, "") },
                onDismiss: { withAnimation(SharedStyle.Motion.bar) { viewModel.dismissStranger(jid, owner: owner) } }
            )

        case .strangersMore(let owner):
            ChatListStrangersMore(isExpanded: viewModel.strangersExpanded.contains(owner)) {
                withAnimation(SharedStyle.Motion.bar) { viewModel.toggleStrangers(owner) }
            }

        case .room(let head):
            ChatListRoomRow(avatars: env.avatars, head: head) { openRoomPage(head) }

        case .chat(let item):
            let row = ChatListRow(
                avatars: env.avatars,
                model: ChatListRowModel(
                    item: item,
                    isBlocked: viewModel.isBlocked(item),
                    isOpen: openChat.map { $0.owner == item.owner && $0.peer == item.peer } ?? false,
                    draft: viewModel.draft(for: item)
                ),
                swipeEdge: live && swipedRow?.rowID == item.id ? swipedRow?.edge : nil,
                onSwipeOpenChange: { edge in
                    swipedRow = edge.map { KitSwipe.Open(rowID: item.id, edge: $0) }
                },
                onAction: { action in rowAction(action, on: item) }
            )
            .equatable()
            if live {
                row.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    rowFrames[item.id] = frame
                    if item.id == initialMenuRowID {
                        rowMenu = ChatListRowMenuTarget(item: item, frame: frame)
                    }
                }
            } else {
                row
            }
        }
    }

    /// enough lines of the tab beside to fill the tallest window while it is swiped in
    static let neighborLines = 30

    /// the tab beside the list while it is swiped: its lines as the list will draw them, at their own height
    @ViewBuilder
    func neighborList(_ folder: String) -> some View {
        let lines = viewModel.linesShown(in: folder)
        Group {
            if lines.isEmpty {
                emptyFolderState(folder)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                listStack(marksTop: false) {
                    VStack(spacing: 0) {
                        ForEach(lines.prefix(Self.neighborLines)) { line in
                            listLine(line, openChat: nil, live: false)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, revealShift)
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }
}

/// What the Chats tab (or in the wide window the rail's workspace in front) tapped again does, one step each tap:
/// a list scrolled down goes to its start, a list at its start goes to the first tab (`firstFolder`, nil where the
/// tabs are not shown).
enum ChatListRetap: Equatable {
    case toTop
    case firstTab(String)

    /// the first tab while the tabs are shown, under the bar on the phone and under the search in the wide window
    static func firstFolder(_ folders: [String], hasAnyChats: Bool, search: String) -> String? {
        hasAnyChats && search.isEmpty ? folders.first : nil
    }

    static func step(isAtTop: Bool, activeFolder: String, firstFolder: String?) -> ChatListRetap {
        guard isAtTop, let firstFolder, firstFolder != activeFolder else { return .toTop }
        return .firstTab(firstFolder)
    }
}

enum ChatListLine: Identifiable, Equatable {
    case account(BareJID)
    case stranger(BareJID, BareJID)
    case strangersMore(BareJID)
    case chat(ChatListItem)
    case room(Muc2Head)

    var id: String {
        switch self {
        case .account(let owner): "account|" + owner.rawValue
        case .stranger(let owner, let jid): "stranger|\(owner.rawValue)|\(jid.rawValue)"
        case .strangersMore(let owner): "strangers|" + owner.rawValue
        case .chat(let item): item.id
        case .room(let head): head.id
        }
    }
}

/// The list's title: given the workspaces' menu it is the workspace in front, its square and name with ▾ that
/// opens the menu (style guide 4в13); with none, the plain title.
struct ChatListTitle: View {
    let title: String
    var subtitle: String?
    var workspace: ChatWorkspace?
    var workspaces: [KitMenuEntry] = []

    var body: some View {
        if workspaces.isEmpty {
            KitBarTitle(title: title, subtitle: subtitle)
        } else {
            KitMenuButton(entries: { workspaces }, label: {
                HStack(spacing: SharedStyle.Space.x6) {
                    if let workspace, !workspace.isEverything {
                        ChatWorkspaceSquare(workspace: workspace)
                    }
                    KitBarTitle(title: title, subtitle: subtitle, opensMenu: true)
                }
            })
        }
    }
}
