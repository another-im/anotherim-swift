import SwiftUI

struct ContactsScreen: View {
    @Environment(\.router) var router
    @StateObject private var viewModel: ContactsViewModel

    init(viewModel: ContactsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Text("Help Me!")
        // VStack(alignment: .center, spacing: 0) {
        //     if viewModel.isEmpty {
        //         emptyContactsView
        //     } else if viewModel.filteredSections.flatMap({ $0 }).isEmpty {
        //         emptySearchResultsView
        //     } else {
        //         contactsView
        //     }
        // }
        // .background(Color.Material.Background.light)
        // .navigationTitle(L10n.Contacts.title)
        // .navigationBarTitleDisplayMode(.inline)
        // .toolbar {
        //     // potentially add sort
        //     SharedNavBarButton(
        //         placement: .topBarTrailing,
        //         image: Image(systemName: "plus")
        //     ) {
        //         router.showScreen(.fullScreenCover) { _ in
        //             // AddContactScreen(   l)
        //             Text("Fix me")
        //         }
        //     }
        // }
        // .toolbarBackground(Material.ultraThin, for: .navigationBar)
        // .toolbarBackground(.visible, for: .navigationBar)
        // .searchable(text: $viewModel.searchText, placement: .navigationBarDrawer(displayMode: .automatic))
        // .onChange(of: changingStep) { _, new in
        //     if new == .failure {
        //         showErrorAlert()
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
    }
}

// MARK: - Subviews
// private extension ContactsScreen {
//     private var emptyContactsView: some View {
//         ContentUnavailableView {
//             Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
//         } description: {
//             Text(L10n.Contacts.Empty.subtitle)
//         }
//         .containerRelativeFrame([.horizontal, .vertical])
//     }
//
//     private var emptySearchResultsView: some View {
//         ContentUnavailableView {
//             Label(L10n.Contacts.Search.emptyTitle, systemImage: "magnifyingglass")
//         } description: {
//             Text(L10n.Contacts.Search.emptySubtitle)
//         }
//         .containerRelativeFrame([.horizontal, .vertical])
//     }
//
//     private var contactsView: some View {
//         List {
//             ForEach(viewModel.filteredSections.keys.sorted(), id: \.self) { jid in
//                 if filteredRosterItems.keys.count > 1 {
//                     SharedSectionTitle(text: jid)
//                 }
//                 let items = filteredRosterItems[jid] ?? []
//                 ForEach(items, id: \.self) { item in
//                     ContactsScreenRow(owner: jid, item: item)
//                 }
//             }
//         }
//         .listStyle(.plain)
//         .background(Color.Material.Background.light)
//         .skeleton { changingStep == .inProgress }
//     }
// }

// MARK: - PRE-NEW
// struct ContactsScreen: View {
//     @StateObject private var viewModel: ContactsViewModel
//     @State private var showsAddContact = false
//     @State private var pendingDelete: ContactRow?
//
//     init(viewModel: ContactsViewModel) {
//         _viewModel = StateObject(wrappedValue: viewModel)
//     }
//
//     var body: some View {
//         NavigationStack {
//             content
//                 .navigationTitle(L10n.Contacts.title)
//                 .toolbar {
//                     ToolbarItem(placement: .topBarTrailing) {
//                         Button {
//                             showsAddContact = true
//                         } label: {
//                             Image(systemName: "plus")
//                                 .font(.icon)
//                                 .padding(6)
//                                 .contentShape(Circle())
//                         }
//                         .disabled(viewModel.clientEntries.isEmpty)
//                     }
//                 }
//                 .toolbarBackground(.visible, for: .navigationBar)
//                 .toolbarBackground(Material.ultraThin, for: .navigationBar)
//         }
//         .searchable(text: $viewModel.searchText, placement: .navigationBarDrawer(displayMode: .automatic))
//         .background(
//             Color.Material.Background.light
//                 .ignoresSafeArea()
//         )
//         .sheet(isPresented: $showsAddContact) {
//             NavigationStack {
//                 AddContactScreen(
//                     viewModel: AddContactViewModel(clientEntries: viewModel.clientEntries)
//                 )
//             }
//         }
//         .alert(
//             L10n.Contacts.deleteContact,
//             isPresented: Binding(
//                 get: { pendingDelete != nil },
//                 set: { isPresented in
//                     if !isPresented {
//                         pendingDelete = nil
//                     }
//                 }
//             )
//         ) {
//             Button(L10n.Global.cancel, role: .cancel) {}
//             Button(L10n.Global.ok, role: .destructive) {
//                 guard let row = pendingDelete else {
//                     return
//                 }
//
//                 Task {
//                     await viewModel.remove(row)
//                     pendingDelete = nil
//                 }
//             }
//         } message: {
//             Text(L10n.Contacts.Delete.message)
//         }
//         .alert(
//             L10n.Global.error,
//             isPresented: Binding(
//                 get: { viewModel.errorText != nil },
//                 set: { isPresented in
//                     if !isPresented {
//                         viewModel.errorText = nil
//                     }
//                 }
//             )
//         ) {
//             Button(L10n.Global.ok, role: .cancel) {}
//         } message: {
//             Text(viewModel.errorText ?? "")
//         }
//         .task {
//             await viewModel.start()
//         }
//         .onDisappear {
//             viewModel.stop()
//         }
//     }
//
//     @ViewBuilder
//     private var content: some View {
//         if viewModel.isEmpty {
//             emptyContactsView
//         } else if viewModel.filteredSections.isEmpty {
//             emptySearchResultsView
//         } else {
//             contactsList
//         }
//     }
//
//     private var contactsList: some View {
//         List {
//             ForEach(viewModel.filteredSections) { section in
//                 if viewModel.usesSections {
//                     Section {
//                         contactRows(section: section)
//                     } header: {
//                         Text(section.owner.rawValue)
//                             .font(.sub1)
//                             .foregroundStyle(Color.Material.Text.sub)
//                             .textCase(nil)
//                     }
//                 } else {
//                     contactRows(section: section)
//                 }
//             }
//         }
//         .listStyle(.plain)
//         .scrollContentBackground(.hidden)
//         .safeAreaInset(edge: .bottom) {
//             Color.clear.frame(height: UIConstants.tabBarHeight)
//         }
//     }
//
//     private func contactRows(section: ContactsSection) -> some View {
//         ForEach(section.items, id: \.jid) { item in
//             ContactListRow(row: ContactRow(owner: section.owner, item: item))
//                 .swipeActions(edge: .trailing, allowsFullSwipe: false) {
//                     Button(role: .destructive) {
//                         pendingDelete = ContactRow(owner: section.owner, item: item)
//                     } label: {
//                         Label(L10n.Contacts.deleteContact, systemImage: "trash")
//                     }
//                 }
//         }
//     }
//
//     private var emptyContactsView: some View {
//         ContentUnavailableView {
//             Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
//         } description: {
//             Text(L10n.Contacts.Empty.subtitle)
//         }
//         .containerRelativeFrame([.horizontal, .vertical])
//     }
//
//     private var emptySearchResultsView: some View {
//         ContentUnavailableView {
//             Label(L10n.Contacts.Search.emptyTitle, systemImage: "magnifyingglass")
//         } description: {
//             Text(L10n.Contacts.Search.emptySubtitle)
//         }
//         .containerRelativeFrame([.horizontal, .vertical])
//     }
// }
//
// private struct ContactListRow: View {
//     let row: ContactRow
//
//     var body: some View {
//         HStack(spacing: UIConstants.defaultSpacing) {
//             Circle()
//                 .fill(Color.Material.Background.dark)
//                 .frame(width: 36, height: 36)
//                 .overlay {
//                     Text(initial)
//                         .font(.body3semibold)
//                         .foregroundStyle(Color.Material.Text.main)
//                 }
//
//             VStack(alignment: .leading, spacing: 2) {
//                 Text(row.item.displayName)
//                     .font(.body2)
//                     .foregroundStyle(Color.Material.Text.main)
//
//                 if row.item.displayName != row.item.jid.rawValue {
//                     Text(row.item.jid.rawValue)
//                         .font(.body4)
//                         .foregroundStyle(Color.Material.Text.sub)
//                 }
//             }
//
//             Spacer()
//         }
//         .padding(.vertical, 4)
//         .contentShape(Rectangle())
//     }
//
//     private var initial: String {
//         row.item.displayName.first.map { String($0).uppercased() } ?? "?"
//     }
// }

// MARK: - LEGACY
// import another_xmpp_swift
// import SwiftUI
//
// struct ContactsScreen: View {
//     @Environment(\.router) var router
//
//     @State private var searchText = ""
//
//     @State private var activeAccounts: Int = 0
//     // key is user's JID.
//     @State private var rosterItems: [String: [RosterItem]] = [:]
//     @State private var changingStep: RosterState.ChangingStep = .idle
//
//     private var filteredRosterItems: [String: [RosterItem]] {
//         if searchText.isEmpty {
//             return rosterItems
//         } else {
//             let lowercasedQuery = searchText.lowercased()
//
//             return rosterItems
//                 .mapValues { items in
//                     items.filter { item in
//                         let nameMatch = item.name?.lowercased().contains(lowercasedQuery) ?? false
//                         let jidMatch = item.jid.lowercased().contains(lowercasedQuery)
//                         return nameMatch || jidMatch
//                     }
//                 }
//                 .filter { !$0.value.isEmpty }
//         }
//     }
//
//     var body: some View {
//         VStack(alignment: .center, spacing: 0) {
//             if rosterItems.values.flatMap({ $0 }).isEmpty {
//                 emptyContactsView
//             } else if filteredRosterItems.values.flatMap({ $0 }).isEmpty {
//                 emptySearchResultsView
//             } else {
//                 contactsView
//             }
//         }
//         .background(Color.Material.Background.light)
//         .navigationTitle(L10n.Contacts.title)
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbar {
//             // potentially add sort
//             SharedNavBarButton(
//                 placement: .topBarTrailing,
//                 image: Image(systemName: "plus")
//             ) {
//                 router.showScreen(.fullScreenCover) { _ in
//                     AddContactOrChannelScreen()
//                 }
//             }
//         }
//         .toolbarBackground(Material.ultraThin, for: .navigationBar)
//         .toolbarBackground(.visible, for: .navigationBar)
//         .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic))
//         .onChange(of: changingStep) { _, new in
//             if new == .failure {
//                 showErrorAlert()
//             } else if new == .done {
//                 Task {
//                     await appStore.send(.roster(.resetStep))
//                 }
//             }
//         }
//         .task {
//             for await state in await appStore.stateStream() {
//                 activeAccounts = state.accounts.list.filter { $0.isActive }.count
//                 rosterItems = state.roster.items
//                 changingStep = state.roster.changeStep
//             }
//         }
//     }
//
//     // MARK: - Subview
//
//     private var contactsView: some View {
//         List {
//             ForEach(filteredRosterItems.keys.sorted(), id: \.self) { jid in
//                 if filteredRosterItems.keys.count > 1 {
//                     SharedSectionTitle(text: jid)
//                 }
//                 let items = filteredRosterItems[jid] ?? []
//                 ForEach(items, id: \.self) { item in
//                     ContactsScreenRow(owner: jid, item: item)
//                 }
//             }
//         }
//         .listStyle(.plain)
//         .background(Color.Material.Background.light)
//         .skeleton { changingStep == .inProgress }
//     }
//
//     private var emptyContactsView: some View {
//         ContentUnavailableView {
//             Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
//         } description: {
//             Text(L10n.Contacts.Empty.subtitle)
//         }
//         .containerRelativeFrame([.horizontal, .vertical])
//     }
//
//     private var emptySearchResultsView: some View {
//         ContentUnavailableView {
//             Label(L10n.Contacts.Search.emptyTitle, systemImage: "magnifyingglass")
//         } description: {
//             Text(L10n.Contacts.Search.emptySubtitle)
//         }
//         .containerRelativeFrame([.horizontal, .vertical])
//     }
//
//     // MARK: - Functions
//
//     private func showErrorAlert() {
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
//     }
// }
//
// private struct ContactsScreenRow: View {
//     @Environment(\.router) var router
//
//     var owner: String
//     var item: RosterItem
//     var name: String {
//         item.name ?? item.jid
//     }
//
//     var body: some View {
//         SharedActionListRow(
//             iconType: .charCircle(name.firstLetter),
//             text: name,
//             controlType: .none
//         )
//         .onTapGesture {
//             startChat()
//         }
//         .swipeActions(edge: .trailing, allowsFullSwipe: false) {
//             Button {
//                 showDeleteAlert()
//             } label: {
//                 Label("", systemImage: "trash")
//             }
//             .tint(Color.red)
//         }
//         .contextMenu(menuItems: {
//             Button(L10n.Contacts.sendMessage, systemImage: "message") {
//                 startChat()
//             }
//
//             Divider()
//
//             Button(L10n.Contacts.editContact) {
//                 print("\nEdit contact not implemented\n")
//             }
//
//             Button(L10n.Contacts.selectContact) {
//                 print("\nSelect contactnot implemented\n")
//             }
//
//             Divider()
//
//             Button(L10n.Contacts.deleteContact, systemImage: "trash", role: .destructive) {
//                 showDeleteAlert()
//             }
//         }, preview: {
//             ConversationPreviewScreen()
//                 .frame(width: 400, height: 400)
//                 .task {
//                     await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
//                 }
//         })
//     }
//
//     private func showDeleteAlert() {
//         router.showAlert(
//             .alert,
//             title: L10n.Contacts.deleteContact,
//             subtitle: L10n.Contacts.Delete.message
//         ) {
//             Button(role: .cancel) {} label: {
//                 Text(L10n.Global.cancel)
//             }
//             Button(role: .destructive) {
//                 Task.detached {
//                     await appStore.send(.roster(.removeContact(owner: owner, jid: item.jid)))
//                 }
//             } label: {
//                 Text(L10n.Global.ok)
//             }
//         }
//     }
//
//     private func startChat() {
//         Task {
//             await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
//         }
//         router.showScreen(.push) { _ in
//             ConversationScreen()
//         }
//     }
// }
