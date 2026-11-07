import SwiftfulRouting
import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @ObservedObject private var viewModel: ChatsListViewModel
    private let onNewChat: () -> Void
    @State private var showsNewGroup = false
    @State private var showsJoinGroup = false
    /// The row whose swipe is open on its "Close" button: one at a time.
    @State private var swipedRowID: String?

    init(viewModel: ChatsListViewModel, onNewChat: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onNewChat = onNewChat
    }

    var body: some View {
        SharedRevealScrollView(
            revealHeight: SharedStyle.SearchBar.height,
            canKeepRevealPresented: {
                !viewModel.searchString.isEmpty
            },
            reveal: {
                SharedSearchBar(text: $viewModel.searchString)
            },
            content: {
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
        )
        .onScrollPhaseChange { _, phase in
            // Scrolling the list shuts an open row.
            guard swipedRowID != nil, phase == .tracking || phase == .interacting else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { swipedRowID = nil }
        }
        .refreshable {
            await viewModel.refresh()
        }
        .sharedTopBar(
            title: String(localized: .chatsListTitle),
            subtitle: topBarSubtitle,
            trailing: {
                Menu {
                    Button(String(localized: .chatsListNewChat), systemImage: "person", action: onNewChat)
                    Button(String(localized: "Rooms.new.title", defaultValue: "New group"), systemImage: "person.3") {
                        showsNewGroup = true
                    }
                    Button(String(localized: "Rooms.join.title", defaultValue: "Join a group"), systemImage: "rectangle.portrait.and.arrow.forward") {
                        showsJoinGroup = true
                    }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(SharedStyle.Fonts.icon)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: SharedStyle.TopBar.actionsHeight, height: SharedStyle.TopBar.actionsHeight)
                        .background {
                            Circle()
                                .fill(SharedStyle.Colors.Background.light)
                                .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
                        }
                }
                .accessibilityLabel(String(localized: .chatsListNewChat))
            }
        )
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

    /// A room just made or joined: straight into its chat.
    private func openRoom(owner: BareJID, room: BareJID) {
        router.showScreen(.push) { _ in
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
                        onClose: item.isClosable ? { close(item) } : nil,
                        isSwipeOpen: swipedRowID == item.id,
                        isAnySwipeOpen: swipedRowID != nil,
                        onSwipeOpenChange: { open in
                            swipedRowID = open ? item.id : nil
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
                defaultValue: "You leave the group and its chat leaves your list; the history is kept. The bookmark stays, with automatic joining turned off, so you can join it again."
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
