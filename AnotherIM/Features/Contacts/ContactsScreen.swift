import SwiftUI

struct ContactsScreen: View {
    @StateObject private var viewModel: ContactsViewModel
    @State private var showsAddContact = false
    @State private var pendingDelete: ContactRow?

    init(viewModel: ContactsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.Contacts.title)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showsAddContact = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.icon)
                                .padding(6)
                                .contentShape(Circle())
                        }
                        .disabled(viewModel.clientEntries.isEmpty)
                    }
                }
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(Material.ultraThin, for: .navigationBar)
        }
        .searchable(text: $viewModel.searchText, placement: .navigationBarDrawer(displayMode: .automatic))
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .sheet(isPresented: $showsAddContact) {
            NavigationStack {
                AddContactScreen(
                    viewModel: AddContactViewModel(clientEntries: viewModel.clientEntries)
                )
            }
        }
        .alert(
            L10n.Contacts.deleteContact,
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingDelete = nil
                    }
                }
            )
        ) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Global.ok, role: .destructive) {
                guard let row = pendingDelete else {
                    return
                }

                Task {
                    await viewModel.remove(row)
                    pendingDelete = nil
                }
            }
        } message: {
            Text(L10n.Contacts.Delete.message)
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorText != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.errorText = nil
                    }
                }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorText ?? "")
        }
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isEmpty {
            emptyContactsView
        } else if viewModel.filteredSections.isEmpty {
            emptySearchResultsView
        } else {
            contactsList
        }
    }

    private var contactsList: some View {
        List {
            ForEach(viewModel.filteredSections) { section in
                if viewModel.usesSections {
                    Section {
                        contactRows(section: section)
                    } header: {
                        Text(section.owner.rawValue)
                            .font(.sub1)
                            .foregroundStyle(Color.Material.Text.sub)
                            .textCase(nil)
                    }
                } else {
                    contactRows(section: section)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: UIConstants.tabBarHeight)
        }
    }

    private func contactRows(section: ContactsSection) -> some View {
        ForEach(section.items, id: \.jid) { item in
            ContactListRow(row: ContactRow(owner: section.owner, item: item))
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDelete = ContactRow(owner: section.owner, item: item)
                    } label: {
                        Label(L10n.Contacts.deleteContact, systemImage: "trash")
                    }
                }
        }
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

private struct ContactListRow: View {
    let row: ContactRow

    var body: some View {
        HStack(spacing: UIConstants.defaultSpacing) {
            Circle()
                .fill(Color.Material.Background.dark)
                .frame(width: 36, height: 36)
                .overlay {
                    Text(initial)
                        .font(.body3semibold)
                        .foregroundStyle(Color.Material.Text.main)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.displayName)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)

                if row.item.displayName != row.item.jid.rawValue {
                    Text(row.item.jid.rawValue)
                        .font(.body4)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var initial: String {
        row.item.displayName.first.map { String($0).uppercased() } ?? "?"
    }
}
