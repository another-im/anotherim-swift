import SwiftUI

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: ContactsListViewModel

    init(viewModel: ContactsListViewModel) {
        self.viewModel = viewModel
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
                } else if !viewModel.hasVisibleRows {
                    if viewModel.searchString.isEmpty {
                        emptyContactsView
                    } else {
                        emptySearchResultsView
                    }
                } else {
                    contactsView
                }
            }
        )
        .sharedTopBar(
            title: String(localized: .contactsTitle),
            subtitle: nil,
            trailing: {
                SharedTopBarButton(
                    image: Image(systemName: "plus"),
                    action: {
                        router.showScreen(.fullScreenCover) { _ in
                            AddContactScreen(
                                viewModel: .init(appEnv: env),
                                onOpenSelfChat: openSelfChat
                            )
                        }
                    }
                )
            }
        )
        .background(SharedStyle.Colors.Background.light)
        .onChange(of: viewModel.changingPhase) { _, new in
            if case .changingError = new {
                router.showAlert(
                    .alert,
                    title: String(localized: .globalError),
                    subtitle: String(localized: .contactsAddErrorPerforming)
                ) {
                    Button(.globalOk, role: .cancel) {
                        viewModel.resetPhase()
                    }
                }
            }
        }
    }

    private var contactsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.visibleOwners, id: \.self) { owner in
                if viewModel.visibleOwners.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }

                ForEach(
                    viewModel.requestOnlyJIDs(for: owner).map { jid in
                        ContactListRowItem(owner: owner, jid: jid, item: nil)
                    }
                ) { row in
                    contactRow(owner: owner, jid: row.jid, item: row.item)
                }

                ForEach(
                    (viewModel.contacts[owner] ?? []).map { item in
                        ContactListRowItem(owner: owner, jid: item.jid, item: item)
                    }
                ) { row in
                    contactRow(owner: owner, jid: row.jid, item: row.item)
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .skeleton { viewModel.changingPhase != .idle }
    }

    private func contactRow(owner: BareJID, jid: BareJID, item: RosterContactSnapshot?) -> some View {
        ContactsListRow(
            owner: owner,
            jid: jid,
            displayName: viewModel.displayName(for: jid, owner: owner),
            item: item,
            presence: viewModel.presences[owner]?[jid],
            hasIncomingRequest: viewModel.subscriptionRequests[owner]?.contains(jid) == true,
            onRequest: {
                Task {
                    await viewModel.requestSubscription(owner: owner, jid: jid)
                }
            },
            onUnsubscribe: {
                Task {
                    await viewModel.unsubscribe(owner: owner, jid: jid)
                }
            },
            onApprove: {
                Task {
                    await viewModel.approveSubscription(owner: owner, jid: jid)
                }
            },
            onReject: {
                Task {
                    await viewModel.rejectSubscription(owner: owner, jid: jid)
                }
            },
            onDelete: {
                guard let item else { return }
                Task {
                    await viewModel.removeContact(owner: owner, item: item)
                }
            },
            onBlock: {
                Task {
                    await viewModel.block(owner: owner, jid: jid)
                }
            }
        )
    }

    private func openSelfChat(owner: BareJID) {
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: .init(
                appEnv: env,
                owner: owner,
                chat: .empty(peerJID: owner)
            ))
        }
    }

    private var emptyContactsView: some View {
        ContentUnavailableView {
            Label(.contactsEmptyTitle, systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(.contactsEmptySubtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var emptySearchResultsView: some View {
        ContentUnavailableView {
            Label(.contactsSearchEmptyTitle, systemImage: "magnifyingglass")
        } description: {
            Text(.contactsSearchEmptySubtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }
}

private struct ContactListRowItem: Identifiable {
    struct ID: Hashable {
        let owner: BareJID
        let jid: BareJID
    }

    let owner: BareJID
    let jid: BareJID
    let item: RosterContactSnapshot?

    var id: ID {
        ID(owner: owner, jid: jid)
    }
}
