import SwiftfulRouting
import SwiftUI

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: ContactsListViewModel
    /// Set when pushed in the desktop list pane (DesktopScreen), which it goes back from.
    private let onBack: (() -> Void)?

    init(viewModel: ContactsListViewModel, onBack: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.onBack = onBack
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
            leading: {
                if let onBack {
                    SharedTopBarButton(image: Image(systemName: "chevron.left"), action: onBack)
                }
            },
            trailing: {
                HStack(spacing: SharedStyle.Spacing.default) {
                    SharedTopBarButton(
                        image: Image(systemName: "arrow.clockwise"),
                        action: {
                            Task {
                                await viewModel.requestRosters()
                            }
                        }
                    )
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
            }
        )
        .background(SharedStyle.Colors.Background.light)
        .onChange(of: viewModel.changingPhase) { _, new in
            if case .changingError(let message) = new {
                router.showAlert(
                    .alert,
                    title: String(localized: .globalError),
                    subtitle: message.isEmpty ? String(localized: .contactsAddErrorPerforming) : message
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

                // One ForEach: a lazy stack keys its rows by ID across
                // sibling ForEach, so a request approved into the roster
                // moved down with its old content, grey and still offering
                // Approve, until the app restarted (BUG_84
                // contacts_list_stale_after_approve).
                ForEach(
                    viewModel.requestOnlyJIDs(for: owner).map { jid in
                        ContactListRowItem(owner: owner, jid: jid, item: nil)
                    } + (viewModel.contacts[owner] ?? []).map { item in
                        ContactListRowItem(owner: owner, jid: item.jid, item: item)
                    }
                ) { row in
                    contactRow(owner: owner, jid: row.jid, item: row.item)
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }

    private func contactRow(owner: BareJID, jid: BareJID, item: RosterContactSnapshot?) -> some View {
        ContactsListRow(
            avatars: env.avatars,
            owner: owner,
            jid: jid,
            displayName: viewModel.displayName(for: jid, owner: owner),
            item: item,
            presence: viewModel.presences[owner]?[jid],
            hasIncomingRequest: viewModel.subscriptionRequests[owner]?.contains(jid) == true,
            isBlocked: viewModel.isBlocked(jid, owner: owner),
            blockingSupported: viewModel.isBlockingSupported(owner: owner),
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
                guard item != nil else { return }
                Task {
                    await viewModel.removeContact(owner: owner, jid: jid)
                }
            },
            onBlock: {
                Task {
                    await viewModel.block(owner: owner, jid: jid)
                }
            },
            onUnblock: {
                Task {
                    await viewModel.unblock(owner: owner, jid: jid)
                }
            }
        )
    }

    private func openSelfChat(owner: BareJID) {
        router.showChat(in: chatPane, owner: owner, peer: owner) {
            ChatScreen(viewModel: .init(
                appEnv: env,
                owner: owner,
                peer: owner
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
    // ID is the name Identifiable gives it.
    // swiftlint:disable:next type_name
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
