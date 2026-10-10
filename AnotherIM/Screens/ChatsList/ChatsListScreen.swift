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
    @State private var showsSearchField = false

    init(viewModel: ChatsListViewModel, desktop: DesktopListActions? = nil, onNewChat: @escaping () -> Void) {
        self.viewModel = viewModel
        self.desktop = desktop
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
        .refreshable {
            await viewModel.refresh()
        }
        .modifier(ChatsListTopBar(
            desktop: desktop,
            subtitle: topBarSubtitle,
            showsSearchField: $showsSearchField,
            searchString: $viewModel.searchString,
            composeMenu: { composeMenu }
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

    /// New chat, new group, join a group: the pencil's menu; on a desk
    /// also Saved messages, as the web client's pencil has it.
    private var composeMenu: some View {
        Menu {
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
        } label: {
            if desktop != nil {
                DesktopHeaderTool { Image(systemName: "square.and.pencil") }
            } else {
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
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(String(localized: .chatsListNewChat))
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

/// The list's header: "Chats" with the pencil on the phone; on a desk, the
/// web client's row -- us (the account menu), then search and the pencil -- with
/// the search field under it while the glass has it out.
private struct ChatsListTopBar<Compose: View>: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    let desktop: DesktopListActions?
    let subtitle: String?
    @Binding var showsSearchField: Bool
    @Binding var searchString: String
    @ViewBuilder let composeMenu: () -> Compose

    func body(content: Content) -> some View {
        if let desktop {
            content.sharedTopBar(
                title: nil,
                subtitle: nil,
                leading: {
                    DesktopListHeaderMe(avatars: env.avatars, account: desktop.account(), actions: desktop)
                },
                trailing: {
                    HStack(spacing: 0) {
                        Button {
                            showsSearchField.toggle()
                            if !showsSearchField {
                                searchString = ""
                            }
                        } label: {
                            DesktopHeaderTool { Image(systemName: "magnifyingglass") }
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("f", modifiers: .command)
                        .accessibilityLabel(String(localized: "ChatsList.search", defaultValue: "Search"))

                        composeMenu()
                    }
                },
                expandable: { _ in
                    if showsSearchField {
                        SharedSearchBar(text: $searchString)
                            .frame(height: SharedStyle.SearchBar.height)
                    }
                }
            )
        } else {
            content.sharedTopBar(
                title: String(localized: .chatsListTitle),
                subtitle: subtitle,
                trailing: {
                    composeMenu()
                }
            )
        }
    }
}
