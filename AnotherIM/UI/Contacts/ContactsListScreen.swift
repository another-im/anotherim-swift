import SwiftfulRouting
import SwiftUI

/// Contacts on the kit: the own bar with the title, Refresh and the add menu (Add contact as a form sheet, Invite a
/// contact), the search field under it; each account's requests first, then its roster groups, each a heading that
/// folds, counts and in a named group's menu renames or deletes it, then the rows. One subscriber, the list's model;
/// the tab tapped again sends the list to the top.
struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.listTopRequests) private var listTopRequests
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: ContactsListViewModel
    @State private var showsInvite = false
    /// folded group sections, by account and group
    @State private var folded: Set<ContactListFoldKey> = []
    @State private var groupPrompt: ContactGroupPrompt?
    @State private var groupName = ""
    /// the row whose swipe is open on its buttons: one at a time
    @State private var swipedRow: KitSwipe.Open?
    @State private var blockQuestion: BlockQuestion?

    private static let topID = "contacts.top"

    init(viewModel: ContactsListViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear
                    .frame(height: 0)
                    .id(Self.topID)
                listContent
            }
            .scrollDismissesKeyboard(.immediately)
            .onScrollPhaseChange { _, phase in
                if phase != .idle, swipedRow != nil {
                    withAnimation(KitSwipe.settle) { swipedRow = nil }
                }
            }
            .refreshable {
                await viewModel.requestRosters()
            }
            .onChange(of: listTopRequests) {
                withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .kitBar(
            background: isWideWindow ? .color(SharedStyle.Colors.Background.light) : .bar,
            titleLeads: isWideWindow,
            title: { KitBarTitle(title: String(localized: .contactsTitle)) },
            trailing: {
                KitBarButton(systemImage: "arrow.clockwise", label: String(localized: "Contacts.refresh", defaultValue: "Refresh")) {
                    Task { await viewModel.requestRosters() }
                }
                addMenu
            },
            strip: {
                KitSearchField(prompt: String(localized: .globalSearch), text: $viewModel.searchString)
                    .padding(.horizontal, SharedStyle.Space.x16)
                    .padding(.vertical, SharedStyle.Space.x6)
            }
        )
        .sharedSheet(isPresented: $showsInvite) {
            InviteContactSheet(env: env)
        }
        .blockQuestion($blockQuestion)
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

    private var addMenu: some View {
        KitMenuButton(entries: {
            [
                .item(KitMenuItem(id: "add", title: String(localized: .contactsAddTitle), systemImage: "person.badge.plus") {
                    router.showScreen(.sheet) { [env] _ in
                        AddContactScreen(viewModel: .init(appEnv: env), onOpenSelfChat: openSelfChat)
                    }
                }),
                .item(KitMenuItem(id: "invite", title: String(localized: "Invite.menu", defaultValue: "Invite a contact…"), systemImage: "qrcode") {
                    showsInvite = true
                })
            ]
        }, label: {
            KitBarGlyph(systemImage: "plus")
        })
        .accessibilityLabel(String(localized: .contactsAddTitle))
    }

    @ViewBuilder
    private var listContent: some View {
        if !viewModel.hasLoaded {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if !viewModel.hasVisibleRows {
            Group {
                if viewModel.searchString.isEmpty {
                    KitEmptyState(
                        title: String(localized: .contactsEmptyTitle),
                        systemImage: "person.crop.circle.badge.questionmark",
                        message: String(localized: .contactsEmptySubtitle)
                    )
                } else {
                    KitEmptyState(
                        title: String(localized: .contactsSearchEmptyTitle),
                        systemImage: "magnifyingglass",
                        message: String(localized: .contactsSearchEmptySubtitle)
                    )
                }
            }
            .containerRelativeFrame([.horizontal, .vertical])
        } else {
            rows
        }
    }

    /// one flat run, the accounts' titles and the groups' headings among the rows, so the lazy stack keeps every
    /// row's place; a contact's id names its section, one in two groups is drawn in both
    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(viewModel.visibleOwners, id: \.self) { owner in
                if viewModel.visibleOwners.count > 1 {
                    KitSectionTitle(text: owner.rawValue)
                        .padding(.horizontal, SharedStyle.Space.x16)
                        .padding(.top, SharedStyle.Space.x16)
                        .padding(.bottom, SharedStyle.Space.x4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(entries(for: owner)) { entry in
                    switch entry.kind {
                    case .header(let section, let hasGroups):
                        if hasGroups {
                            groupHeader(owner: owner, section: section)
                        }

                    case .row(let jid, let item, let section):
                        contactRow(owner: owner, jid: jid, item: item, section: section, rowID: entry.id.description)
                    }
                }
            }
        }
    }

    /// the requests from people not in the roster, then each group's heading and, unless folded, its contacts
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
                groupName = group
                groupPrompt = .rename(owner: owner, group: group)
            },
            onDelete: {
                guard let group = section.group else { return }
                confirmDelete(group, owner: owner)
            }
        )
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
            subtitle: String(localized: "Contacts.groups.deleteMessage", defaultValue: "Delete the group \(group)? Its contacts stay")
        ) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Contacts.groups.deleteConfirm", defaultValue: "Delete"), role: .destructive) {
                Task { await viewModel.deleteGroup(group, owner: owner) }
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
                Task { await viewModel.changeGroups(change, owner: owner, jids: [jid]) }
            },
            onNewGroup: { mode in
                groupName = ""
                groupPrompt = .newGroup(owner: owner, jid: jid, mode: mode)
            }
        )
    }

    private func contactRow(owner: BareJID, jid: BareJID, item: RosterContactSnapshot?, section: ContactGroups.Section.Key?, rowID: String) -> some View {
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
            swipeEdge: swipedRow?.rowID == rowID ? swipedRow?.edge : nil,
            onSwipeOpenChange: { edge in
                swipedRow = edge.map { KitSwipe.Open(rowID: rowID, edge: $0) }
            },
            onRequest: { Task { await viewModel.requestSubscription(owner: owner, jid: jid) } },
            onUnsubscribe: { Task { await viewModel.unsubscribe(owner: owner, jid: jid) } },
            onApprove: { Task { await viewModel.approveSubscription(owner: owner, jid: jid) } },
            onReject: { Task { await viewModel.rejectSubscription(owner: owner, jid: jid) } },
            onDelete: {
                guard item != nil else { return }
                Task { await viewModel.removeContact(owner: owner, jid: jid) }
            },
            onBlock: {
                let name = viewModel.displayName(for: jid, owner: owner)
                Task {
                    let target = await env.reportTarget(jid, name: name, account: owner)
                    blockQuestion = BlockQuestion(kind: .contact, name: name, report: target) { [viewModel] in
                        await viewModel.block(owner: owner, jid: jid)
                    }
                }
            },
            onUnblock: { Task { await viewModel.unblock(owner: owner, jid: jid) } },
            groupMenu: item.map { groupMenu(owner: owner, jid: jid, item: $0, section: section) }
        )
    }

    private func openSelfChat(owner: BareJID) {
        router.showChat(in: chatPane, owner: owner, peer: owner, .init(appEnv: env, owner: owner, peer: owner))
    }
}

/// One line of an account's part of the list: a group's heading or a contact.
private struct ContactListEntry: Identifiable {
    enum Kind {
        case header(ContactGroups.Section, hasGroups: Bool)
        /// `section` is nil for a request from someone not in the roster
        case row(jid: BareJID, item: RosterContactSnapshot?, section: ContactGroups.Section.Key?)
    }

    enum RowID: Hashable, CustomStringConvertible {
        case header(owner: BareJID, section: ContactGroups.Section.Key)
        case row(owner: BareJID, jid: BareJID, section: ContactGroups.Section.Key?)

        var description: String {
            switch self {
            case .header(let owner, let section): "h \(owner.rawValue) \(section)"
            case .row(let owner, let jid, let section): "r \(owner.rawValue) \(jid.rawValue) \(String(describing: section))"
            }
        }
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
