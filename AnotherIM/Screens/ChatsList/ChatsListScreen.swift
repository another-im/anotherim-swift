import SwiftfulRouting
import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @ObservedObject private var viewModel: ChatsListViewModel
    private let onNewChat: () -> Void
    /// The desktop layout's header (DesktopScreen); nil on the phone, with its tabs.
    private let desktop: DesktopListActions?
    @State private var showsNewGroup = false
    @State private var showsJoinGroup = false

    init(viewModel: ChatsListViewModel, desktop: DesktopListActions? = nil, onNewChat: @escaping () -> Void) {
        self.viewModel = viewModel
        self.desktop = desktop
        self.onNewChat = onNewChat
    }

    var body: some View {
        listScroll
            .refreshable {
                await viewModel.refresh()
            }
            .modifier(ChatsListTopBar(
                desktop: desktop,
                subtitle: topBarSubtitle,
                searchString: $viewModel.searchString,
                composeItems: { composeItems }
            ))
            .background(SharedStyle.Colors.Background.light)
            .sheet(isPresented: $showsNewGroup) {
                NewGroupSheet(onCreated: openRoom)
                    .environmentObject(env)
            }
            .sheet(isPresented: $showsJoinGroup) {
                JoinRoomSheet(onJoined: openRoom)
                    .environmentObject(env)
            }
    }

    /// New chat, new group, join a group: the pencil's menu, drawn by the
    /// layout's header; on a desk also Saved messages, as the web client's
    /// pencil has it.
    @ViewBuilder private var composeItems: some View {
        Button(String(localized: .chatsListNewChat), systemImage: "person", action: onNewChat)
        if let desktop, let owner = desktop.account()?.id {
            Button(String(localized: "ChatsList.savedMessages", defaultValue: "Saved messages"), systemImage: "bookmark") {
                desktop.openSavedMessages(owner)
            }
        }
        Button(String(localized: "Rooms.new.title", defaultValue: "New group"), systemImage: "person.3") {
            showsNewGroup = true
        }
        Button(String(localized: "Rooms.join.title", defaultValue: "Join a group"), systemImage: "rectangle.portrait.and.arrow.forward") {
            showsJoinGroup = true
        }
    }

    /// A room just made or joined: straight into its chat.
    private func openRoom(owner: BareJID, room: BareJID) {
        router.showChat(in: chatPane, owner: owner, peer: room) {
            ChatScreen(viewModel: ChatViewModel(
                appEnv: env,
                owner: owner,
                peer: room,
                entry: viewModel.entry(owner: owner, jid: RoomAddress.chat(room.rawValue)),
                isRoom: true
            ))
        }
    }

    private var topBarSubtitle: String? {
        if viewModel.loadError != nil {
            return String(localized: .chatsListErrorRefreshFailed)
        }
        return viewModel.isSynchronizing ? String(localized: .chatsListSyncing) : nil
    }

    /// The phone pulls its search field down from the top of the list. A
    /// desk has search in the header (DesktopChatsListHeader) instead: the
    /// pull-down field there laid itself out again and again against the
    /// header's search row, and the Mac app hung on it ("Observation
    /// tracking feedback loop detected", a UIFieldEditor; 2026-10-10).
    @ViewBuilder private var listScroll: some View {
        if desktop != nil {
            SharedRevealScrollView { listContent }
        } else {
            SharedRevealScrollView(
                revealHeight: SharedStyle.SearchBar.height,
                canKeepRevealPresented: {
                    !viewModel.searchString.isEmpty
                },
                reveal: {
                    SharedSearchBar(text: $viewModel.searchString)
                },
                content: { listContent }
            )
        }
    }

    @ViewBuilder private var listContent: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if viewModel.loadError != nil, !viewModel.hasAnyChats {
            errorView
        } else if !viewModel.hasVisibleRows {
            if viewModel.searchString.isEmpty {
                emptyChatsView
            } else {
                emptySearchResultsView
            }
        } else {
            chatsView
        }
    }

    private var chatsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.chats.keys.sorted(), id: \.self) { owner in
                if viewModel.chats.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }
                ForEach(viewModel.chats[owner] ?? []) { item in
                    ChatListRow(
                        avatars: env.avatars,
                        item: item,
                        displayName: viewModel.displayName(for: item),
                        isBlocked: viewModel.isBlocked(item),
                        onMute: { choice in
                            Task { await viewModel.mute(item, choice: choice) }
                        },
                        onUnmute: {
                            Task { await viewModel.unmute(item) }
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
                        onLeaveRoom: {
                            confirmLeave(item)
                        },
                        onAcceptInvite: {
                            Task { await viewModel.acceptRoomInvite(item) }
                        },
                        onDeclineInvite: {
                            Task { await viewModel.declineRoomInvite(item) }
                        }
                    )
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }

    /// Leaving a group from its row (web's "Leave and close"): confirmed.
    private func confirmLeave(_ item: ChatListItem) {
        router.showAlert(
            .alert,
            title: String(localized: "Rooms.leave", defaultValue: "Leave group"),
            subtitle: String(localized: "Rooms.leave.message", defaultValue: "You will stop getting messages from this group. Its history stays on this device.")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.leaveRoom(item) }
            } label: {
                Text(String(localized: "Rooms.leave", defaultValue: "Leave group"))
            }
        }
    }

    /// NOTIFY.md §4: Block is confirmed.
    private func confirmBlock(_ item: ChatListItem) {
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.actions.block"),
            subtitle: String(localized: "ChatsList.block.message", defaultValue: "Messages and calls from this contact will be refused by the server.")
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

/// The list's header, the layout's own: MobileChatsListHeader on the
/// phone, DesktopChatsListHeader (with DesktopListActions) on a desk.
private struct ChatsListTopBar<ComposeItems: View>: ViewModifier {
    let desktop: DesktopListActions?
    let subtitle: String?
    @Binding var searchString: String
    @ViewBuilder let composeItems: () -> ComposeItems

    func body(content: Content) -> some View {
        if let desktop {
            content.modifier(DesktopChatsListHeader(actions: desktop, searchString: $searchString, composeItems: composeItems))
        } else {
            content.modifier(MobileChatsListHeader(subtitle: subtitle, composeItems: composeItems))
        }
    }
}
