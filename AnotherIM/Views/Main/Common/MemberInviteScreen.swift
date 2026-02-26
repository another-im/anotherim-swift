import SwiftUI
import another_xmpp_swift

struct MemberInviteScreen: View {
    @Environment(\.router) var router

    @State private var changingStep: RosterState.ChangingStep = .idle

    @State private var contacts: [RosterItem] = []
    @Binding var chosenContacts: Set<RosterItem>
    let onConfirmSelection: ((Set<RosterItem>) -> Void)?

    @State private var searchText = ""

    init(
        chosenContacts: Binding<Set<RosterItem>>,
        onConfirmSelection: ((Set<RosterItem>) -> Void)? = nil
    ) {
        self._chosenContacts = chosenContacts
        self.onConfirmSelection = onConfirmSelection
    }

    private var filteredContacts: [RosterItem] {
        if searchText.isEmpty {
            return contacts
        } else {
            let lowercasedQuery = searchText.lowercased()

            return contacts
                .filter { item in
                    let nameMatch = item.name?.lowercased().contains(lowercasedQuery) ?? false
                    let jidMatch = item.jid.lowercased().contains(lowercasedQuery)
                    return nameMatch || jidMatch
                }
        }
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            if contacts.isEmpty {
                Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
            } else if filteredContacts.isEmpty {
                emptySearchResultsView
            } else {
                contactsView
            }
        }
        .background(Color.Material.Background.dark)
        .navigationTitle(L10n.Contacts.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.Global.confirm) {
                    onConfirmSelection?(chosenContacts)
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
                .disabled(chosenContacts.isEmpty)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic))
        .task {
            for await state in await appStore.stateStream() {
                contacts = state.roster.items.flatMap(\.value)
                changingStep = state.roster.changeStep
            }
        }
    }

    private var contactsView: some View {
        List(contacts, id: \.id, selection: $chosenContacts) { contact in
            GroupMemberRow(
                contact: contact,
                type: .invite
            )
            .tag(contact)
        }
        .listStyle(.plain)
        .background(.clear)
        .environment(\.editMode, .constant(.active))
        .skeleton { changingStep == .inProgress }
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
