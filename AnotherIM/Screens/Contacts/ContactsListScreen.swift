import SwiftfulRouting
import SwiftUI

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.isWideWindow) private var isWideWindow
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: ContactsListViewModel
    @State private var showsInvite = false
    /// Folded group sections, by account and group.
    @State private var folded: Set<ContactListFoldKey> = []
    @State private var groupPrompt: ContactGroupPrompt?
    @State private var groupName = ""

    init(viewModel: ContactsListViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        Group {
            if isWideWindow {
                ScrollView {
                    listContent
                }
                .scrollsToTopOnReselect()
            } else {
                SharedRevealScrollView(
                    revealHeight: SharedStyle.SearchBar.height,
                    canKeepRevealPresented: {
                        !viewModel.searchString.isEmpty
                    },
                    reveal: {
                        SharedSearchBar(text: $viewModel.searchString)
                    },
                    content: {
                        listContent
                    }
                )
                .scrollsToTopOnReselect()
            }
        }
        .sharedTopBar(
            title: String(localized: .contactsTitle),
            subtitle: nil,
            trailing: {
                HStack(spacing: SharedStyle.Space.x12) {
                    SharedTopBarButton(
                        image: Image(systemName: "arrow.clockwise"),
                        action: {
                            Task {
                                await viewModel.requestRosters()
                            }
                        }
                    )
                    addMenu
                }
            },
            expandable: { _ in
                if isWideWindow {
                    SharedSearchBar(text: $viewModel.searchString)
                }
            }
        )
        .background(SharedStyle.Colors.Background.light)
        .sheet(isPresented: $showsInvite) {
            InviteContactSheet(env: env)
        }
        .alert(
            groupPrompt?.title ?? "",
            isPresented: Binding(get: { groupPrompt != nil }, set: { if !$0 { groupPrompt = nil } }),
            presenting: groupPrompt
        ) { prompt in
            TextField(String(localized: "Contacts.groups.name", defaultValue: "Name"), text: $groupName)
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(prompt.confirm) {
                submit(prompt, name: groupName)
            }
        }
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

    /// The "+": add a contact by address, or invite one with a code.
    private var addMenu: some View {
        Menu {
            Button(String(localized: .contactsAddTitle), systemImage: "person.badge.plus") {
                router.showScreen(.sheet) { _ in
                    AddContactScreen(
                        viewModel: .init(appEnv: env),
                        onOpenSelfChat: openSelfChat
                    )
                }
            }
            Button(String(localized: "Invite.menu", defaultValue: "Invite a contact…"), systemImage: "qrcode") {
                showsInvite = true
            }
        } label: {
            Image(systemName: "plus")
                .font(SharedStyle.Fonts.glyph)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(width: SharedStyle.TopBar.actionsHeight, height: SharedStyle.TopBar.actionsHeight)
                .background {
                    Circle()
                        .fill(SharedStyle.Colors.Background.light)
                        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
                }
        }
        .accessibilityLabel(String(localized: .contactsAddTitle))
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
                // contacts_list_stale_after_approve). The group headings are
                // rows of it too, and a contact's ID names its section: one
                // in two groups is drawn in both.
                ForEach(entries(for: owner)) { entry in
                    switch entry.kind {
                    case .header(let section, let hasGroups):
                        if hasGroups {
                            groupHeader(owner: owner, section: section)
                        }

                    case .row(let jid, let item, let section):
                        contactRow(owner: owner, jid: jid, item: item, section: section)
                    }
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
    }

    /// The account's rows: the requests from people not in the roster, then
    /// each group's heading and, unless folded, its contacts.
    private func entries(for owner: BareJID) -> [ContactListEntry] {
        var entries = viewModel.requestOnlyJIDs(for: owner).map { jid in
            ContactListEntry(owner: owner, kind: .row(jid: jid, item: nil, section: nil))
        }
        let sections = viewModel.groupSections(for: owner)
        let hasGroups = sections.contains { $0.group != nil }
        for section in sections {
            entries.append(ContactListEntry(owner: owner, kind: .header(section, hasGroups: hasGroups)))
            guard !isFolded(owner: owner, section: section.key) else { continue }
            entries += section.items.map { item in
                ContactListEntry(owner: owner, kind: .row(jid: item.jid, item: item, section: section.key))
            }
        }
        return entries
    }

    private func isFolded(owner: BareJID, section: ContactGroups.Section.Key) -> Bool {
        viewModel.searchString.isEmpty && folded.contains(ContactListFoldKey(owner: owner, section: section))
    }

    private func groupHeader(owner: BareJID, section: ContactGroups.Section) -> some View {
        let key = ContactListFoldKey(owner: owner, section: section.key)
        return ContactGroupHeader(
            title: section.group ?? String(localized: "Contacts.groups.none", defaultValue: "No group"),
            count: section.items.count,
            folded: isFolded(owner: owner, section: section.key),
            canFold: viewModel.searchString.isEmpty,
            isGroup: section.group != nil,
            onToggle: {
                if folded.remove(key) == nil {
                    folded.insert(key)
                }
            },
            onRename: {
                guard let group = section.group else { return }
                ask(.rename(owner: owner, group: group))
            },
            onDelete: {
                guard let group = section.group else { return }
                confirmDelete(group, owner: owner)
            }
        )
    }

    private func ask(_ prompt: ContactGroupPrompt) {
        groupName = prompt.initialName
        groupPrompt = prompt
    }

    private func submit(_ prompt: ContactGroupPrompt, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            switch prompt {
            case .newGroup(let owner, let jid, let mode):
                await viewModel.changeGroups(mode == .move ? .move(name) : .add(name), owner: owner, jids: [jid])

            case .rename(let owner, let group):
                await viewModel.renameGroup(group, to: name, owner: owner)
            }
        }
    }

    private func confirmDelete(_ group: String, owner: BareJID) {
        router.showAlert(
            .alert,
            title: String(localized: "Contacts.groups.deleteTitle", defaultValue: "Delete group"),
            subtitle: String(
                localized: "Contacts.groups.deleteMessage",
                defaultValue: "Delete the group \(group)? Its contacts stay"
            )
        ) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Contacts.groups.deleteConfirm", defaultValue: "Delete"), role: .destructive) {
                Task {
                    await viewModel.deleteGroup(group, owner: owner)
                }
            }
        }
    }

    private func groupMenu(owner: BareJID, jid: BareJID, item: RosterContactSnapshot, section: ContactGroups.Section.Key?) -> ContactGroupMenu {
        var sectionGroup: String?
        if case .group(let name) = section {
            sectionGroup = name
        }
        return ContactGroupMenu(
            groups: viewModel.groupNames(for: owner),
            current: item.groups,
            section: sectionGroup,
            onChange: { change in
                Task {
                    await viewModel.changeGroups(change, owner: owner, jids: [jid])
                }
            },
            onNewGroup: { mode in
                ask(.newGroup(owner: owner, jid: jid, mode: mode))
            }
        )
    }

    private func contactRow(owner: BareJID, jid: BareJID, item: RosterContactSnapshot?, section: ContactGroups.Section.Key?) -> some View {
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
            },
            groupMenu: item.map { groupMenu(owner: owner, jid: jid, item: $0, section: section) }
        )
    }

    private func openSelfChat(owner: BareJID) {
        router.showChat(in: chatPane, owner: owner, peer: owner, .init(
            appEnv: env,
            owner: owner,
            peer: owner
        ))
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

/// One row of an account's part of the list: a group's heading or a contact.
private struct ContactListEntry: Identifiable {
    enum Kind {
        case header(ContactGroups.Section, hasGroups: Bool)
        /// `section` is `nil` for a request from someone not in the roster.
        case row(jid: BareJID, item: RosterContactSnapshot?, section: ContactGroups.Section.Key?)
    }

    enum RowID: Hashable {
        case header(owner: BareJID, section: ContactGroups.Section.Key)
        case row(owner: BareJID, jid: BareJID, section: ContactGroups.Section.Key?)
    }

    let owner: BareJID
    let kind: Kind

    var id: RowID {
        switch kind {
        case .header(let section, _):
            .header(owner: owner, section: section.key)

        case .row(let jid, _, let section):
            .row(owner: owner, jid: jid, section: section)
        }
    }
}

private struct ContactListFoldKey: Hashable {
    let owner: BareJID
    let section: ContactGroups.Section.Key
}

private extension ContactsListScreen {
    @ViewBuilder
    var listContent: some View {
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
}
