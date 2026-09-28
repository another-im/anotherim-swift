import SwiftfulRouting
import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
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
                        }
                    )
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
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
