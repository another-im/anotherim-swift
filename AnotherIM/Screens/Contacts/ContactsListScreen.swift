import another_xmpp
import SwiftUI

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ContactsListViewModel

    init(viewModel: ContactsListViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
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
        .background(Color.Material.Background.light)
        .navigationTitle(L10n.Contacts.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // potentially add sort
            SharedNavBarButton(
                placement: .topBarTrailing,
                image: Image(systemName: "plus")
            ) {
                router.showScreen(.fullScreenCover) { _ in
                    // AddContactOrChannelScreen()
                    Text("ADD HERE")
                }
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .searchable(
            text: $viewModel.searchString,
            placement: .navigationBarDrawer(displayMode: .automatic)
        )
        // .onChange(of: changingStep) { _, new in
        //     if new == .failure {
        //         router.showAlert(
        //             .alert,
        //             title: L10n.Global.Error.title,
        //             subtitle: L10n.Contacts.Performing.error
        //         ) {
        //             Button(L10n.Global.ok, role: .cancel) {
        //                 Task {
        //                     await appStore.send(.roster(.resetStep))
        //                 }
        //             }
        //         }
        //     } else if new == .done {
        //         Task {
        //             await appStore.send(.roster(.resetStep))
        //         }
        //     }
        // }
        // .task {
        //     for await state in await appStore.stateStream() {
        //         activeAccounts = state.accounts.list.filter { $0.isActive }.count
        //         rosterItems = state.roster.items
        //         changingStep = state.roster.changeStep
        //     }
        // }
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    // MARK: - Subview
    private var contactsView: some View {
        List {
            ForEach(viewModel.contacts.keys.sorted(), id: \.self) { jid in
                if viewModel.contacts.count > 1 {
                    SharedSectionTitle(text: jid.rawValue)
                }
                let items = viewModel.contacts[jid] ?? []
                ForEach(items) { item in
                    ContactsScreenRow(owner: jid, item: item)
                }
            }
        }
        .listStyle(.plain)
        .background(Color.Material.Background.light)
        // .skeleton { changingStep == .inProgress }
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
    @Environment(\.router) var router

    var owner: another_xmpp.BareJID
    var item: another_xmpp.RosterItem
    var name: String {
        item.name ?? item.jid.rawValue
    }

    var body: some View {
        SharedActionListRow(
            iconType: .charCircle(name.firstLetter),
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
                print("remove here")
                // Task.detached {
                //     await appStore.send(.roster(.removeContact(owner: owner, jid: item.jid)))
                // }
            } label: {
                Text(L10n.Global.ok)
            }
        }
    }

    private func startChat() {
        // Task {
        //     await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
        // }
        // router.showScreen(.push) { _ in
        //     ConversationScreen()
        // }
    }
}
