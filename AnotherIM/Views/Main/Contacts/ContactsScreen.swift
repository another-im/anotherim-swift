import another_xmpp_swift
import SwiftUI

struct ContactsScreen: View {
    @Environment(\.router) var router

    @State private var searchText = ""

    @State private var activeAccounts: Int = 0
    // key is user's JID.
    @State private var rosterItems: [String: [RosterItem]] = [:]
    @State private var changingStep: RosterState.ChangingStep = .idle

    private var filteredRosterItems: [String: [RosterItem]] {
        if searchText.isEmpty {
            return rosterItems
        } else {
            let lowercasedQuery = searchText.lowercased()

            return rosterItems
                .mapValues { items in
                    items.filter { item in
                        let nameMatch = item.name?.lowercased().contains(lowercasedQuery) ?? false
                        let jidMatch = item.jid.lowercased().contains(lowercasedQuery)
                        return nameMatch || jidMatch
                    }
                }
                .filter { !$0.value.isEmpty }
        }
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            if rosterItems.values.flatMap({ $0 }).isEmpty {
                emptyContactsView
            } else if filteredRosterItems.values.flatMap({ $0 }).isEmpty {
                emptySearchResultsView
            } else {
                contactsView
            }
        }
        .background(Color.Material.Background.light)
        .navigationTitle(L10n.Contacts.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // potentially add sort
            ToolbarItem(placement: .topBarTrailing) {
                SharedNavBarButton(
                    image: Image(systemName: "plus"),
                    action: {
                        router.showScreen(.fullScreenCover) { _ in
                            AddContactOrChannelScreen()
                        }
                    }
                )
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic))
        .onChange(of: changingStep) { _, new in
            if new == .failure {
                showErrorAlert()
            } else if new == .done {
                Task {
                    await appStore.send(.roster(.resetStep))
                }
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                activeAccounts = state.accounts.list.filter { $0.isActive }.count
                rosterItems = state.roster.items
                changingStep = state.roster.changeStep
            }
        }
    }

    // MARK: - Subview

    private var contactsView: some View {
        List {
            ForEach(filteredRosterItems.keys.sorted(), id: \.self) { jid in
                if filteredRosterItems.keys.count > 1 {
                    SharedSectionTitle(text: jid)
                }
                let items = filteredRosterItems[jid] ?? []
                ForEach(items, id: \.self) { item in
                    ContactsScreenRow(owner: jid, item: item)
                }
            }
        }
        .listStyle(.plain)
        .background(Color.Material.Background.light)
        .skeleton { changingStep == .inProgress }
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

    // MARK: - Functions

    private func showErrorAlert() {
        router.showAlert(
            .alert,
            title: L10n.Global.Error.title,
            subtitle: L10n.Contacts.Performing.error
        ) {
            Button(L10n.Global.ok, role: .cancel) {
                Task {
                    await appStore.send(.roster(.resetStep))
                }
            }
        }
    }
}

private struct ContactsScreenRow: View {
    @Environment(\.router) var router

    var owner: String
    var item: RosterItem
    var name: String {
        item.name ?? item.jid
    }

    var body: some View {
        SharedListRow(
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
        .contextMenu(menuItems: {
            Button(L10n.Contacts.sendMessage, systemImage: "message") {
                startChat()
            }
            
            Divider()

            Button(L10n.Contacts.editContact) {
                print("\nEdit contact not implemented\n")
            }

            Button(L10n.Contacts.selectContact) {
                print("\nSelect contactnot implemented\n")
            }

            Divider()

            Button(L10n.Contacts.deleteContact, systemImage: "trash", role: .destructive) {
                showDeleteAlert()
            }
        }, preview: {
            ConversationPreviewScreen()
                .frame(width: 400, height: 400)
                .task {
                    await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
                }
        })
    }

    private func showDeleteAlert() {
        router.showAlert(.alert, title: L10n.Contacts.deleteContact, subtitle: L10n.Contacts.Delete.message, alert: {
            Button(role: .cancel) {} label: {
                Text(L10n.Global.cancel)
            }
            Button(role: .destructive) {
                Task.detached {
                    await appStore.send(.roster(.removeContact(owner: owner, jid: item.jid)))
                }
            } label: {
                Text(L10n.Global.ok)
            }
        })
    }

    private func startChat() {
        Task {
            await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
        }
        router.showScreen(.push) { _ in
            ConversationScreen()
        }
    }
}
