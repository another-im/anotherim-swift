import another_xmpp
import SwiftfulRouting
import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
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

    // MARK: - Subviews
    private var chatsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.chats.keys.sorted(), id: \.self) { jid in
                if viewModel.chats.keys.count > 1 {
                    SharedSectionTitle(text: jid.rawValue)
                }
                ForEach(viewModel.chats[jid] ?? []) { chat in
                    ChatListRow(
                        owner: jid,
                        chatSummary: chat,
                        avatar: avatar(for: chat, owner: jid)
                    )
                }
            }
        }
        .background(Color.Material.Background.light)
    }

    private func avatar(for chat: ChatSummary, owner: BareJID) -> AvatarImage? {
        switch chat.source {
        case let .direct(jid):
            return viewModel.avatars[owner]?[jid]

        default:
            return nil
        }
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
