import another_xmpp
import SwiftUI
import UIKit

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ContactsListViewModel

    init(viewModel: ContactsListViewModel) {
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
                if viewModel.contacts.values.flatMap({ $0 }).isEmpty {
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
            title: L10n.Contacts.title,
            subtitle: nil,
            trailing: {
                SharedTopBarButton(
                    image: Image(systemName: "plus"),
                    action: {
                        router.showScreen(.fullScreenCover) { _ in
                            AddContactScreen(viewModel: .init(appEnv: env))
                        }
                    }
                )
            }
        )
        .background(Color.Material.Background.light)
        .onChange(of: viewModel.changingPhase) { _, new in
            if case .changingError = new {
                router.showAlert(
                    .alert,
                    title: L10n.Global.error,
                    subtitle: L10n.Contacts.Add.Error.performing
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        viewModel.resetPhase()
                    }
                }
            }
        }
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    // MARK: - Subview
    private var contactsView: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.contacts.keys.sorted(), id: \.self) { jid in
                if viewModel.contacts.count > 1 {
                    SharedSectionTitle(text: jid.rawValue)
                }
                let items = viewModel.contacts[jid] ?? []
                ForEach(items) { item in
                    ContactsScreenRow(
                        owner: jid,
                        item: item,
                        avatar: viewModel.avatars[jid]?[item.jid]
                    ) {
                        Task {
                            await viewModel.removeContact(owner: jid, item: item)
                        }
                    }
                }
            }
        }
        .background(Color.Material.Background.light)
        .skeleton { viewModel.changingPhase != .idle }
    }

    private var emptyContactsView: some View {
        ContentUnavailableView {
            Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(L10n.Contacts.Empty.subtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var emptySearchResultsView: some View {
        ContentUnavailableView {
            Label(L10n.Contacts.Search.emptyTitle, systemImage: "magnifyingglass")
        } description: {
            Text(L10n.Contacts.Search.emptySubtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }
}

private struct ContactsScreenRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) var router

    var owner: another_xmpp.BareJID
    var item: another_xmpp.RosterItem
    var avatar: another_xmpp.AvatarImage?
    var name: String {
        item.name ?? item.jid.rawValue
    }

    let onDelete: () -> Void

    private var iconType: SharedListRowIconType {
        guard let avatar, let image = UIImage(data: avatar.data) else {
            return .charCircle(name.firstLetter)
        }
        return .image(Image(uiImage: image), .clear)
    }

    var body: some View {
        SharedActionListRow(
            iconType: iconType,
            text: name,
            controlType: .none
        )
        .onTapGesture {
            startChat()
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                showDeleteAlert()
            } label: {
                Label("", systemImage: "trash")
            }
            .tint(Color.red)
        }
        .contextMenu(
            menuItems: {
                Button(L10n.Contacts.Action.sendMessage, systemImage: "message") {
                    startChat()
                }

                Divider()

                Button(L10n.Contacts.Action.editContact) {
                    print("\nEdit contact not implemented\n")
                }

                Button(L10n.Contacts.Action.selectContact) {
                    print("\nSelect contactnot implemented\n")
                }

                Divider()

                Button(L10n.Contacts.Action.deleteContact, systemImage: "trash", role: .destructive) {
                    showDeleteAlert()
                }
            }
            // , preview: {
            //     ConversationPreviewScreen()
            //         .frame(width: 400, height: 400)
            //         .task {
            //             await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
            //         }
            // }
        )
    }

    private func showDeleteAlert() {
        router.showAlert(
            .alert,
            title: L10n.Contacts.Action.deleteContact,
            subtitle: L10n.Contacts.Delete.message
        ) {
            Button(role: .cancel) {} label: {
                Text(L10n.Global.cancel)
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Text(L10n.Global.ok)
            }
        }
    }

    private func startChat() {
        // router.showScreen(.push) { _ in
        //     ChatScreen(
        //         viewModel: .init(
        //             appEnv: env,
        //             owner: owner,
        //             chat: .init(
        //                 source: .direct(item.jid),
        //                 title: name,
        //                 lastMessage: nil
        //             )
        //         )
        //     )
        // }
    }
}
