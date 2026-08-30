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
            revealHeight: UIConstants.SearchBar.height,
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
            title: L10n.ChatsList.title,
            subtitle: topBarSubtitle,
            trailing: {
                SharedTopBarButton(
                    image: Image(systemName: "square.and.pencil"),
                    action: onNewChat
                )
                .accessibilityLabel(L10n.ChatsList.newChat)
            }
        )
        .background(Color.Material.Background.light)
    }

    private var topBarSubtitle: String? {
        if viewModel.loadError != nil {
            return L10n.ChatsList.Error.refreshFailed
        }
        return viewModel.isSynchronizing ? L10n.ChatsList.syncing : nil
    }

    private var chatsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.chats.keys.sorted(), id: \.self) { owner in
                if viewModel.chats.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }
                ForEach(viewModel.chats[owner] ?? []) { chat in
                    ChatListRow(
                        avatars: env.avatars,
                        owner: owner,
                        chatSummary: chat,
                        displayName: viewModel.displayName(for: chat.peerJID, owner: owner),
                        onBlock: chat.peerJID == owner ? nil : {
                            blockChat(owner: owner, chat: chat)
                        }
                    )
                }
            }
        }
        .background(Color.Material.Background.light)
    }

    func blockChat(owner: BareJID, chat: ChatSummarySnapshot) {
        Task {
            await viewModel.block(owner: owner, peerJID: chat.peerJID)
        }
    }

    private var emptyChatsView: some View {
        ContentUnavailableView {
            Label(L10n.ChatsList.Empty.title, systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text(L10n.ChatsList.Empty.subtitle)
        } actions: {
            Button(L10n.ChatsList.newChat, action: onNewChat)
                .buttonStyle(.borderedProminent)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var emptySearchResultsView: some View {
        ContentUnavailableView {
            Label(L10n.ChatsList.Search.emptyTitle, systemImage: "magnifyingglass")
        } description: {
            Text(L10n.ChatsList.Search.emptySubtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label(L10n.ChatsList.Error.title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(L10n.ChatsList.Error.subtitle)
        } actions: {
            Button(L10n.Global.retry) {
                Task {
                    await viewModel.refresh()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }
}
