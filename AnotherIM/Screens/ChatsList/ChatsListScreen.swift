import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: ChatsListViewModel
    private let onNewChat: () -> Void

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
        .refreshable {
            await viewModel.refresh()
        }
        .sharedTopBar(
            title: String(localized: .chatsListTitle),
            subtitle: topBarSubtitle,
            trailing: {
                SharedTopBarButton(
                    image: Image(systemName: "square.and.pencil"),
                    action: onNewChat
                )
                .accessibilityLabel(String(localized: .chatsListNewChat))
            }
        )
        .background(SharedStyle.Colors.Background.light)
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
                ForEach(
                    (viewModel.chats[owner] ?? []).map { chat in
                        ChatListRowItem(owner: owner, chat: chat)
                    }
                ) { row in
                    ChatListRow(
                        avatars: env.avatars,
                        owner: owner,
                        chatSummary: row.chat,
                        displayName: viewModel.displayName(for: row.chat.peerJID, owner: owner),
                        onBlock: row.chat.peerJID == owner ? nil : {
                            blockChat(owner: owner, chat: row.chat)
                        }
                    )
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }

    func blockChat(owner: BareJID, chat: ChatSummarySnapshot) {
        Task {
            await viewModel.block(owner: owner, peerJID: chat.peerJID)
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
            Text(String(localized: .chatsListErrorSubtitle))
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

private struct ChatListRowItem: Identifiable {
    struct ID: Hashable {
        let owner: BareJID
        let peerJID: BareJID
    }

    let owner: BareJID
    let chat: ChatSummarySnapshot

    var id: ID {
        ID(owner: owner, peerJID: chat.peerJID)
    }
}
