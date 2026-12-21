import Combine
import SwiftfulRouting
import SwiftUI

/// The chat list on the kit: the own bar with the title, the new chat menu and the folders as capsules under it,
/// the search hidden over the list until it is pulled down (in the wide window it stands in the bar), the rows,
/// the messages a search found. One subscriber, the list's model; every row is fed values and drawn again only
/// when they change.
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
    @State var showsMuc2Join = false
    @State var showsInvite = false
    @State var blockQuestion: BlockQuestion?
    /// the row whose swipe is open on its buttons, and on which side: one at a time
    @State var swipedRow: KitSwipe.Open?
    /// the open folder tapped again so far
    @State private var folderTopRequests = 0
    /// the list stands at its start, for the Chats tab tapped again (`ChatListRetap`)
    @State private var isAtTop = true
    /// how far the phone's pulled search moves the list down, for the tab drawn beside it in a swipe
    @State private var revealShift: CGFloat = 0
    /// the phone's list sent to its start, by its own scroll (`KitRevealScroll`)
    @State private var revealTopRequests = 0
    /// a tab the list slides to as a swipe would take it there
    @State private var pageGo: KitPageGo<String>?
    /// the row held for its menu
    @State private var rowMenu: ChatListRowMenuTarget?
    /// the list stood at its start when the search opened: its Cancel takes it back there
    @State private var searchFromTop = true
    /// the start of today, for the rows' time labels; moved on by `dayChanges`
    @State private var today = Self.startOfToday

    private static let topID = "chats.top"
    private static let neighborTopID = "chats.neighbor.top"

    init(viewModel: ChatsListViewModel, onNewChat: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onNewChat = onNewChat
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
                onSelect: selectSwipedTab,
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
            .onChange(of: viewModel.isSearchOpen) { _, isOpen in searchOpened(isOpen, proxy) }
        }
        .background(SharedStyle.Colors.Background.light)
        .kitBar(
            background: isWideWindow ? .color(SharedStyle.Colors.Background.light) : .bar,
            titleLeads: isWideWindow,
            title: {
                KitBarTitle(title: String(localized: .chatsListTitle), subtitle: subtitle)
            },
            trailing: {
                newChatMenu
            },
            strip: {
                strip
            }
        )
        .overlay { rowMenuOverlay }
        .sharedSheet(isPresented: $showsNewGroup) {
            NewGroupSheet(onCreated: openRoom)
                .environmentObject(env)
        }
        .sharedSheet(isPresented: $showsJoinGroup) {
            JoinRoomSheet(onJoined: openRoom)
                .environmentObject(env)
        }
        .sharedSheet(isPresented: $showsMuc2Join) {
            Muc2JoinSheet(store: env.muc2, onJoined: openMuc2Room)
                .environmentObject(env)
        }
        .sharedSheet(isPresented: $showsInvite) {
            InviteContactSheet(env: env)
        }
        .blockQuestion($blockQuestion)
        .onAppear(perform: handRowsToMuc2)
        .onChange(of: viewModel.chats) { _, _ in handRowsToMuc2() }
        .onReceive(Self.dayChanges) { _ in
            let day = Self.startOfToday
            if day != today { today = day }
        }
    }

    // MARK: - Bar

    private var subtitle: String? {
        if viewModel.loadError != nil {
            return String(localized: .chatsListErrorRefreshFailed)
        }
        return viewModel.isSynchronizing ? String(localized: .chatsListSyncing) : nil
    }

    /// the rooms with channels hear the rows, to draw a room's channels as one row
    private func handRowsToMuc2() {
        for (owner, items) in viewModel.chats {
            env.muc2.setRows(items.map(\.entry), owner: owner)
        }
    }

    /// on the phone the search is hidden over the list until it is pulled down (owner's decision 7); in the wide
    /// window it stands in the bar
    @ViewBuilder
    private func scroll(@ViewBuilder _ content: @escaping () -> some View) -> some View {
        if isWideWindow {
            ScrollView(content: content)
        } else {
            KitRevealScroll(keeps: viewModel.isSearchOpen || !viewModel.searchString.isEmpty, revealRequests: searchRequests, topRequests: revealTopRequests, shift: $revealShift) {
                searchField
                    .background(SharedStyle.Colors.Background.light)
            } content: {
                content()
            }
        }
    }

    /// the scroll's column: the mark the list goes back to, then the list; the tab drawn beside it in a swipe
    /// stands in the same column, so its rows land where the list draws them
    private func listStack(marksTop: Bool = true, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 0)
                .id(marksTop ? Self.topID : Self.neighborTopID)
            content()
        }
    }

    private var searchField: some View {
        KitSearchField(prompt: String(localized: .globalSearch), text: $viewModel.searchString, focusRequests: searchRequests, isActive: $viewModel.isSearchOpen)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x6)
    }

    /// the folders under the bar are swiped through on the list (style guide 4в0), while there is a list to sort
    /// and no search over it
    private var swipesTabs: Bool {
        viewModel.hasAnyChats && viewModel.searchString.isEmpty && viewModel.folders.count > 1
    }

    private var strip: some View {
        VStack(spacing: 0) {
            ChatListStorageStrip(notices: env.storageNotices)
            OwnVerifyStrip(verify: env.ownVerify)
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
                        set: { id in selectSwipedTab(id) }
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

    private var newChatEntries: [KitMenuEntry] {
        [
            .item(KitMenuItem(id: "new.chat", title: String(localized: .chatsListNewChat), systemImage: "person", action: onNewChat)),
            .item(KitMenuItem(id: "new.group", title: String(localized: "Rooms.new.title", defaultValue: "New group"), systemImage: "person.3") {
                showsNewGroup = true
            }),
            .item(KitMenuItem(id: "new.join", title: String(localized: "Rooms.join.title", defaultValue: "Join a group"), systemImage: "rectangle.portrait.and.arrow.forward") {
                showsJoinGroup = true
            }),
            .item(KitMenuItem(id: "new.muc2", title: String(localized: "Muc2.menu", defaultValue: "Room with channels…"), systemImage: "square.stack.3d.up") {
                showsMuc2Join = true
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
        let isSearching = !viewModel.searchString.isEmpty
        return LazyVStack(spacing: 0) {
            ForEach(viewModel.chats.keys.sorted(), id: \.self) { owner in
                if viewModel.chats.count > 1 {
                    sectionTitle(owner.rawValue)
                }
                if !isSearching {
                    ChatListStrangers(
                        senders: viewModel.blockedStrangers.rows(owner),
                        name: { viewModel.strangerName($0, owner: owner) },
                        onAdd: { addStranger($0, owner: owner) },
                        onDismiss: { viewModel.dismissStranger($0, owner: owner) }
                    )
                }
                // a room with channels is one row, its page on a tap (style guide 4в31)
                Muc2GroupedRows(
                    store: env.muc2,
                    avatars: env.avatars,
                    owner: owner,
                    items: viewModel.chats[owner] ?? [],
                    grouping: !isSearching,
                    today: today,
                    onOpenRoom: openMuc2Room
                ) { item in
                    chatRow(item, openChat: openChat, live: true)
                }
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
                        today: today,
                        onOpen: { open(hit, entry: chat.entry, name: chat.name, isRoom: isRoom) }
                    )
                }
            }
        }
        // the Mac's tabs go by the trackpad, so a mouse drag moves the row from anywhere
        .environment(\.kitSwipeEdgesOnly, swipesTabs && !SharedStyle.isMac)
    }

    /// one chat's row; `live` false draws it for the tab beside the list while it is swiped, nothing to touch
    private func chatRow(_ item: ChatListItem, openChat: (owner: BareJID, peer: BareJID)?, live: Bool) -> some View {
        ChatListRow(
            avatars: env.avatars,
            model: ChatListRowModel(
                item: item,
                today: today,
                isBlocked: viewModel.isBlocked(item),
                canBlock: env.supportsBlocking(item.owner),
                isOpen: openChat.map { $0.owner == item.owner && $0.peer == item.peer } ?? false
            ),
            swipeEdge: live && swipedRow?.rowID == item.id ? swipedRow?.edge : nil,
            onSwipeOpenChange: { edge in
                swipedRow = edge.map { KitSwipe.Open(rowID: item.id, edge: $0) }
            },
            onAction: { action in rowAction(action, on: item) }
        )
        .equatable()
    }

    /// a tap while a swipe or the menu is open only shuts it; a hold lifts the row
    private func rowAction(_ action: ChatListRowAction, on item: ChatListItem) {
        switch action {
        case .tap where rowMenu != nil:
            break

        case .tap where swipedRow != nil:
            withAnimation(KitSwipe.settle) { swipedRow = nil }

        case .menu(let frame):
            guard rowMenu == nil, frame != .zero else { return }
            withAnimation(KitSwipe.settle) { swipedRow = nil }
            rowMenu = ChatListRowMenuTarget(item: item, frame: frame)

        default:
            act(action, on: item)
        }
    }

    @ViewBuilder private var rowMenuOverlay: some View {
        if let target = rowMenu {
            ChatListRowMenuOverlay(
                target: target,
                model: ChatListRowModel(
                    item: target.item,
                    today: today,
                    isBlocked: viewModel.isBlocked(target.item),
                    canBlock: env.supportsBlocking(target.item.owner),
                    isLifted: true
                ),
                avatars: env.avatars,
                onAction: { act($0, on: target.item) },
                onDismiss: { rowMenu = nil }
            )
        }
    }
}

extension ChatsListScreen {
    /// the Chats tab tapped again: an open search closed as its Cancel closes it, and the list to its start; else
    /// the list to its start, and from there to the first tab (style guide 4в2)
    private func retap(_ proxy: ScrollViewProxy) {
        if viewModel.isSearchOpen || !viewModel.searchString.isEmpty {
            viewModel.searchString = ""
            viewModel.isSearchOpen = false
            toTop(proxy)
            return
        }
        let first = ChatListRetap.firstFolder(viewModel.folders.map(\.id), hasAnyChats: viewModel.hasAnyChats, search: viewModel.searchString)
        switch ChatListRetap.step(isAtTop: isAtTop, activeFolder: viewModel.activeFolderID, firstFolder: first) {
        case .toTop:
            toTop(proxy)

        case .firstTab(let id):
            swipedRow = nil
            pageGo = KitPageGo(page: id, serial: (pageGo?.serial ?? 0) + 1)
        }
    }

    /// the search's Cancel takes the list back to its start, when it stood there as the search opened
    private func searchOpened(_ isOpen: Bool, _ proxy: ScrollViewProxy) {
        if isOpen {
            searchFromTop = isAtTop
        } else if searchFromTop {
            toTop(proxy)
        }
    }

    /// on the phone the list's own scroll goes to its start: the mark here is drawn moved down under an open search
    private func toTop(_ proxy: ScrollViewProxy) {
        swipedRow = nil
        if isWideWindow {
            withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.topID, anchor: .top) }
        } else {
            revealTopRequests += 1
        }
    }

    /// the tab a swipe or a capsule settled on: drawn at once, any open row shut
    private func selectSwipedTab(_ id: String) {
        swipedRow = nil
        viewModel.selectFolder(id)
    }

    /// scrolling the list shuts an open row
    private func closeSwipeOnScroll(_: ScrollPhase, _ phase: ScrollPhase) {
        guard swipedRow != nil, phase == .tracking || phase == .interacting else { return }
        withAnimation(KitSwipe.settle) { swipedRow = nil }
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

    static var startOfToday: Date {
        ChatDateFormatting.autoupdatingCalendar.startOfDay(for: .now)
    }

    /// when today may have become another day: midnight, the clock or the time zone set, the app back in front
    static let dayChanges = Publishers.MergeMany(
        [
            Notification.Name.NSCalendarDayChanged,
            UIApplication.significantTimeChangeNotification,
            Notification.Name.NSSystemTimeZoneDidChange,
            UIApplication.didBecomeActiveNotification
        ].map { NotificationCenter.default.publisher(for: $0) }
    )
    .receive(on: DispatchQueue.main)

    /// enough rows of the tab beside to fill the tallest window while it is swiped in
    private static let neighborRows = 30

    /// the tab beside the list while it is swiped: its rows as the list will draw them, at their own height
    @ViewBuilder
    private func neighborList(_ folder: String) -> some View {
        let chats = viewModel.chatsShown(in: folder)
        Group {
            if chats.isEmpty {
                emptyFolderState(folder)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                listStack(marksTop: false) {
                    VStack(spacing: 0) {
                        ForEach(chats.keys.sorted(), id: \.self) { owner in
                            if chats.count > 1 {
                                sectionTitle(owner.rawValue)
                            }
                            Muc2GroupedRows(
                                store: env.muc2,
                                avatars: env.avatars,
                                owner: owner,
                                items: Array((chats[owner] ?? []).prefix(Self.neighborRows)),
                                grouping: true,
                                today: today,
                                onOpenRoom: { _, _ in },
                                row: { item in chatRow(item, openChat: nil, live: false) }
                            )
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

/// What the Chats tab tapped again does, one step each tap: a list scrolled down goes to its start, a list at
/// its start goes to the first tab (`firstFolder`, nil where the tabs are not shown).
enum ChatListRetap: Equatable {
    case toTop
    case firstTab(String)

    static func firstFolder(_ folders: [String], hasAnyChats: Bool, search: String) -> String? {
        hasAnyChats && search.isEmpty ? folders.first : nil
    }

    static func step(isAtTop: Bool, activeFolder: String, firstFolder: String?) -> ChatListRetap {
        guard isAtTop, let firstFolder, firstFolder != activeFolder else { return .toTop }
        return .firstTab(firstFolder)
    }
}
