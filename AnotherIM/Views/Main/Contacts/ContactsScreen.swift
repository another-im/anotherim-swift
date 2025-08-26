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
                .mapValues { $0.filter { $0.name?.lowercased().contains(lowercasedQuery) ?? false } }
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
                addContactButton
            }
        }
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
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
    
    private var addContactButton: some View {
        Button(
            action: {
                router.showScreen(.fullScreenCover) { _ in
                    AddContactOrChannelScreen()
                }
            }, label: {
                Image(systemName: "plus")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .font(.head2semibold)
                    .frame(width: 20, height: 20)
                    .foregroundStyle(Color.Material.Elements.active)
                    .padding(12)
            })
    }
    
    private var contactsView: some View {
        List {
            ForEach(rosterItems.keys.sorted(), id: \.self) { jid in
                if rosterItems.keys.count > 1 {
                    SharedSectionTitle(text: jid)
                }
                let items = rosterItems[jid] ?? []
                ForEach(items, id: \.self) { item in
                    ContactsScreenRow(item: item)
                }
            }
        }
        .listStyle(.plain)
        .background(Color.Material.Background.light)
        .skeleton { changingStep == .inProgress }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
    
    private var emptyContactsView: some View {
        ScrollView {
            ContentUnavailableView {
                Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
            } description: {
                Text(L10n.Contacts.Empty.subtitle)
            }
        }
        .background(Color.Material.Background.light)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
    
    private var emptySearchResultsView: some View {
        ScrollView {
            ContentUnavailableView {
                Label(L10n.Contacts.Search.emptyTitle, systemImage: "magnifyingglass")
            } description: {
                Text(L10n.Contacts.Search.emptySubtitle)
            }
        }
        .background(Color.Material.Background.light)
        .ignoresSafeArea(.keyboard, edges: .bottom)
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

    var item: RosterItem
    var name: String {
        item.name ?? (item.jid ?? item.id)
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
        .contextMenu {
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
        }
    }

    private func showDeleteAlert() {
        router.showAlert(.alert, title: L10n.Contacts.deleteContact, subtitle: L10n.Contacts.Delete.message, alert: {
            Button(role: .cancel) {} label: {
                Text(L10n.Global.cancel)
            }
            Button(role: .destructive) {
                guard let jid = item.jid else { return }
                Task.detached {
                    await appStore.send(.roster(.removeContact(owner: item.owner, jid: jid)))
                }
            } label: {
                Text(L10n.Global.ok)
            }
        })
    }

    private func startChat() {
        print("\nstart chat not implemented\n")
        
        // Task {
        //     guard let jid = item.jid else { return }
        //     await store.dispatch(action: .chatAction(.openChatWith(owner: item.owner, participant: jid)))
        //     router.showScreen(.push) { _ in
        //         ConversationScreen()
        //             .navigationBarHidden(true)
        //     }
        // }
    }
}
