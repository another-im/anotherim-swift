import SwiftUI

struct ChatsListScreen: View {
    @StateObject private var viewModel: ChatsListViewModel

    init(viewModel: ChatsListViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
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
                Group {
                    if viewModel.chats.values.flatMap({ $0 }).isEmpty {
                        if viewModel.searchString.isEmpty {
                            emptyChatsView
                        } else {
                            emptySearchResultsView
                        }
                    } else {
                        chatsView
                    }
                }
            }
        )
        .sharedTopBar(
            title: L10n.ChatsList.title,
            subtitle: nil
        )
        .background(Color.Material.Background.light)
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    private var chatsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.chats.keys.sorted(), id: \.self) { owner in
                if viewModel.chats.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }
                ForEach(viewModel.chats[owner] ?? []) { chat in
                    ChatListRow(
                        owner: owner,
                        chatSummary: chat,
                        avatar: viewModel.avatars[owner]?[chat.peerJID]
                    )
                }
            }
        }
        .background(Color.Material.Background.light)
    }

    private var emptyChatsView: some View {
        ContentUnavailableView {
            Label(L10n.ChatsList.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(L10n.ChatsList.Empty.subtitle)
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
}
