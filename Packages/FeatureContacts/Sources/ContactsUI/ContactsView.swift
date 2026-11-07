import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ContactsCore
import SwiftUI

/// The contacts tab: the people asking to see our status as one row on top
/// (their page is the shell's, `onOpenRequests`), then every enabled
/// account's contacts by letter with an index, searched by name or address.
/// A chosen contact is `selection`; the shell opens their chat. A row's menu
/// (and its swipes) message, call (`onCall`, while `canCall`), open the
/// chat's details (`onInfo`), rename, fetch the picture again, ask for or
/// share status, block and remove; what loses something asks first. Add
/// Contact is the shell's (`onAddContact`, with the account to add to).
public struct ContactsView: View {
    let model: ContactsModel
    @Binding var selection: ChatID?
    let canCall: Bool
    let onCall: (ChatID, Bool) -> Void
    let onInfo: (ChatID) -> Void
    let onAddContact: (String) -> Void
    /// Open the contact requests (the shell's page); nil: the list shows none.
    let onOpenRequests: (() -> Void)?
    @State private var confirming: Confirm?
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.standard
    @State private var renaming: Target?
    @State private var newName = ""
    @State private var grouping: Target?

    /// A contact and the account whose roster holds them.
    struct Target: Identifiable, Hashable {
        let contact: Contact
        let account: String
        var id: ChatID { chat }
        var chat: ChatID { ChatID(account: account, jid: contact.jid) }
    }

    private enum Confirm: Identifiable {
        case block(Target), remove(Target), stopSharing(Target)

        var id: String {
            switch self {
            case .block(let target): "block \(target.account) \(target.contact.jid)"
            case .remove(let target): "remove \(target.account) \(target.contact.jid)"
            case .stopSharing(let target): "stop \(target.account) \(target.contact.jid)"
            }
        }

        var target: Target {
            switch self {
            case .block(let target), .remove(let target), .stopSharing(let target): target
            }
        }
    }

    public init(
        model: ContactsModel, selection: Binding<ChatID?>, canCall: Bool = true, onCall: @escaping (ChatID, Bool) -> Void = { _, _ in },
        onInfo: @escaping (ChatID) -> Void = { _ in }, onAddContact: @escaping (String) -> Void = { _ in }, onOpenRequests: (() -> Void)? = nil
    ) {
        self.model = model
        _selection = selection
        (self.canCall, self.onCall, self.onInfo, self.onAddContact, self.onOpenRequests) = (canCall, onCall, onInfo, onAddContact, onOpenRequests)
    }

    public var body: some View {
        @Bindable var model = model
        List(selection: $selection) {
            Group { rows }
            #if os(iOS)
                // Every row clear over the wallpaper, as the chat list's.
                .listRowBackground(Color.clear)
            #endif
        }
        .sectionIndexShown()
        #if os(macOS)
        .searchable(text: $model.query, placement: .sidebar, prompt: Text("Name or address", bundle: .module))
        #else
        .listStyle(.plain)
        .searchable(text: $model.query, prompt: Text("Name or address", bundle: .module))
        #endif
        .refreshable { await model.reload() }
        .overlay { emptyState }
        #if os(iOS)
        // Over the chats' wallpaper, as the chat list is.
        .scrollContentBackground(.hidden)
        .background { WallpaperBackground(wallpaper).ignoresSafeArea() }
        #endif
        .navigationTitle(Text("Contacts", bundle: .module))
        .toolbar {
            if !model.groupNames.isEmpty {
                ToolbarItem(placement: .primaryAction) { groupFilter }
            }
            ToolbarItem(placement: .primaryAction) { addButton }
        }
        .sheet(item: $grouping) { target in
            GroupsSheet(contact: target.contact, known: model.groupNames) { groups in
                Task { await model.setGroups(target.contact, account: target.account, groups) }
            }
        }
        .accessibilityIdentifier("contacts.list")
        .task { await model.follow() }
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .alert(Text("Rename", bundle: .module), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { target in
            TextField(text: $newName, prompt: Text(verbatim: target.contact.jid)) { Text("Name", bundle: .module) }
                .accessibilityIdentifier("contacts.rename.name")
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button {
                let name = newName
                Task { await model.rename(target.contact, account: target.account, to: name) }
            } label: {
                Text("Save", bundle: .module)
            }
            .accessibilityIdentifier("contacts.rename.save")
        } message: { target in
            Text("The name you see for \(target.contact.jid). Empty, it is theirs.", bundle: .module)
        }
        .confirmationDialog(
            confirming.map { confirmTitle($0) } ?? Text(verbatim: ""),
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming
        ) { which in
            Button(role: .destructive) { Task { await confirmed(which) } } label: { confirmAction(which) }
        } message: { which in
            confirmMessage(which)
        }
    }
}

extension ContactsView {
    // MARK: Pieces

    /// The requests row and the contacts by account and letter.
    @ViewBuilder private var rows: some View {
        if !model.requests.isEmpty, let onOpenRequests {
            Section {
                Button(action: onOpenRequests) {
                    HStack {
                        Label { Text("Contact Requests", bundle: .module).foregroundStyle(.primary) } icon: { Image(systemName: "person.crop.circle.badge.questionmark") }
                        Spacer(minLength: Space.small)
                        UnreadBadge(count: model.requests.count).accessibilityHidden(true)
                    }
                }
                .accessibilityValue(Text(verbatim: "\(model.requests.count)"))
                .accessibilityIdentifier("contacts.requests")
            }
        }
        ForEach(model.sections) { section in
            Section {
                ForEach(section.contacts) { contact in
                    row(Target(contact: contact, account: section.account))
                }
            } header: {
                header(section)
            }
            .modifier(IndexLetter(letter: section.indexed ? section.letter : nil))
        }
    }

    /// The letter; with several accounts, the account's address over its first.
    @ViewBuilder
    private func header(_ section: ContactsModel.Section) -> some View {
        if model.showsAccounts, section.opensAccount {
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(verbatim: section.account).font(.headline).foregroundStyle(.primary)
                Text(verbatim: section.letter)
            }
        } else {
            Text(verbatim: section.letter)
        }
    }

    private func row(_ target: Target) -> some View {
        let contact = target.contact
        let callable = canCall && !contact.blocked
        return PeerRow(
            Text(verbatim: contact.shownName),
            subtitle: contact.status?.isEmpty == false ? Text(verbatim: contact.status ?? "") : addressLine(contact.jid, under: contact.shownName),
            avatar: Avatar(name: contact.shownName, jid: contact.jid, account: target.account, presence: contact.presence)
        ) {
            if contact.blocked { Tag(Text("Blocked", bundle: .module), style: .tinted(.negative)) }
        }
        .contentShape(.rect)
        .tag(target.chat)
        .accessibilityIdentifier("contacts.row.\(contact.jid)")
        .swipeActions(edge: .leading) {
            Button { selection = target.chat } label: {
                Label { Text("Message", bundle: .module) } icon: { Image(systemName: "message") }
            }
            .accentTint()
            if callable {
                Button { onCall(target.chat, false) } label: {
                    Label { Text("Audio Call", bundle: .module) } icon: { Image(systemName: "phone") }
                }
                .tint(.positive)
            }
        }
        .swipeActions(edge: .trailing) {
            // Not `.destructive`: that role takes the row away before the question is answered.
            Button { confirming = .remove(target) } label: {
                Label { Text("Remove", bundle: .module) } icon: { Image(systemName: "person.badge.minus") }
            }
            .tint(.negative)
        }
        .contextMenu {
            menu(target, callable: callable)
        } preview: {
            ContactCard(contact: contact, account: target.account)
        }
    }

    @ViewBuilder
    private func menu(_ target: Target, callable: Bool) -> some View {
        let contact = target.contact
        Button { selection = target.chat } label: {
            Label { Text("Message", bundle: .module) } icon: { Image(systemName: "message") }
        }
        if callable {
            Button { onCall(target.chat, false) } label: {
                Label { Text("Audio Call", bundle: .module) } icon: { Image(systemName: "phone") }
            }
            Button { onCall(target.chat, true) } label: {
                Label { Text("Video Call", bundle: .module) } icon: { Image(systemName: "video") }
            }
        }
        Button { onInfo(target.chat) } label: {
            Label { Text("Info", bundle: .module) } icon: { Image(systemName: "info.circle") }
        }
        Divider()
        Button {
            newName = contact.name == contact.jid ? "" : contact.name
            renaming = target
        } label: {
            Label { Text("Rename", bundle: .module) } icon: { Image(systemName: "pencil") }
        }
        Button { grouping = target } label: {
            Label { Text("Groups…", bundle: .module) } icon: { Image(systemName: "folder") }
        }
        Button { Task { await model.refreshAvatar(contact, account: target.account) } } label: {
            Label { Text("Refresh Picture", bundle: .module) } icon: { Image(systemName: "arrow.clockwise") }
        }
        ForEach(model.sharing(contact, account: target.account), id: \.self) { sharing in
            switch sharing {
            case .share:
                Button { Task { await model.perform(.share, contact, account: target.account) } } label: {
                    Label { Text("Share My Status", bundle: .module) } icon: { Image(systemName: "eye") }
                }

            case .ask:
                Button { Task { await model.perform(.ask, contact, account: target.account) } } label: {
                    Label { Text("Ask to See Their Status", bundle: .module) } icon: { Image(systemName: "person.crop.circle.badge.questionmark") }
                }

            case .stop:
                Button { confirming = .stopSharing(target) } label: {
                    Label { Text("Stop Sharing", bundle: .module) } icon: { Image(systemName: "eye.slash") }
                }
            }
        }
        Divider()
        if contact.blocked {
            Button { Task { await model.setBlocked(contact, account: target.account, false) } } label: {
                Label { Text("Unblock", bundle: .module) } icon: { Image(systemName: "hand.raised.slash") }
            }
        } else {
            Button(role: .destructive) { confirming = .block(target) } label: {
                Label { Text("Block", bundle: .module) } icon: { Image(systemName: "hand.raised") }
            }
        }
        Button(role: .destructive) { confirming = .remove(target) } label: {
            Label { Text("Remove from Contacts", bundle: .module) } icon: { Image(systemName: "person.badge.minus") }
        }
    }

    /// One account: a button; several: which account the contact is added to.
    /// Only one roster group's contacts, or everyone.
    private var groupFilter: some View {
        @Bindable var model = model
        return Menu {
            Picker(selection: $model.group) {
                Text("All Contacts", bundle: .module).tag(String?.none)
                ForEach(model.groupNames, id: \.self) { Text(verbatim: $0).tag(String?.some($0)) }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            Label { Text("Groups", bundle: .module) } icon: { Image(systemName: model.group == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
        }
        .accessibilityIdentifier("contacts.groups")
    }

    @ViewBuilder
    private var addButton: some View {
        let label = Label { Text("Add Contact", bundle: .module) } icon: { Image(systemName: "person.badge.plus") }
        if model.accounts.count > 1 {
            Menu {
                ForEach(model.accounts, id: \.self) { account in
                    Button { onAddContact(account) } label: { Text(verbatim: account) }
                }
            } label: {
                label
            }
            .accessibilityIdentifier("contacts.add")
        } else {
            Button { if let account = model.accounts.first { onAddContact(account) } } label: { label }
                .disabled(model.accounts.isEmpty)
                .accessibilityIdentifier("contacts.add")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.isLoaded {
            ProgressView()
        } else if model.sections.isEmpty {
            if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView.search(text: model.query)
            } else if model.requests.isEmpty {
                ContentUnavailableView {
                    Label { Text("No contacts yet", bundle: .module) } icon: { Image(systemName: "person.2") }
                } description: {
                    Text("Add someone by their address to write to them and see when they are online.", bundle: .module)
                } actions: {
                    if let account = model.accounts.first {
                        Button { onAddContact(account) } label: { Text("Add Contact", bundle: .module) }
                            .prominentButton()
                            .accessibilityIdentifier("contacts.empty.add")
                    }
                }
            }
        }
    }

    // MARK: Asking first

    private func confirmed(_ which: Confirm) async {
        let target = which.target
        switch which {
        case .block: await model.setBlocked(target.contact, account: target.account, true)
        case .remove: await model.remove(target.contact, account: target.account)
        case .stopSharing: await model.perform(.stop, target.contact, account: target.account)
        }
    }

    private func confirmTitle(_ which: Confirm) -> Text {
        let name = which.target.contact.shownName
        return switch which {
        case .block: Text("Block \(name)?", bundle: .module)
        case .remove: Text("Remove \(name) from contacts?", bundle: .module)
        case .stopSharing: Text("Stop sharing your status with \(name)?", bundle: .module)
        }
    }

    private func confirmAction(_ which: Confirm) -> Text {
        switch which {
        case .block: Text("Block", bundle: .module)
        case .remove: Text("Remove", bundle: .module)
        case .stopSharing: Text("Stop Sharing", bundle: .module)
        }
    }

    private func confirmMessage(_ which: Confirm) -> Text {
        switch which {
        case .block: Text("They cannot write to you or see your status.", bundle: .module)
        case .remove: Text("You stop seeing each other's status, and your chat with them is deleted from this device.", bundle: .module)
        case .stopSharing: Text("They will no longer see when you are online. They can ask again.", bundle: .module)
        }
    }
}

/// The letter a section gives the index; nil: a letter an earlier section gave already.
private struct IndexLetter: ViewModifier {
    let letter: String?

    func body(content: Content) -> some View {
        if let letter {
            content.sectionIndex(letter)
        } else {
            content
        }
    }
}

/// A row menu's preview: the picture large, the name, the address, the status.
private struct ContactCard: View {
    let contact: Contact
    let account: String

    var body: some View {
        VStack(spacing: Space.small) {
            AvatarView(Avatar(name: contact.shownName, jid: contact.jid, account: account, presence: contact.presence), size: AvatarSize.profile)
            Text(verbatim: contact.shownName).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if contact.shownName != contact.jid {
                Text(verbatim: contact.jid).font(.subheadline).foregroundStyle(.secondary)
            }
            if let status = contact.status, !status.isEmpty {
                Text(verbatim: status).font(.subheadline).multilineTextAlignment(.center)
            }
            if contact.blocked { Tag(Text("Blocked", bundle: .module), style: .tinted(.negative)) }
        }
        .padding(Space.large)
        .frame(minWidth: 260)
    }
}

#Preview("Contacts") {
    NavigationStack {
        ContactsView(model: ContactsModel(client: .fixture()), selection: .constant(nil), onOpenRequests: {})
    }
}

#Preview("Contacts, dark") {
    NavigationStack {
        ContactsView(model: ContactsModel(client: .fixture()), selection: .constant(nil), onOpenRequests: {})
    }
    .preferredColorScheme(.dark)
}

#Preview("Two accounts") {
    NavigationStack {
        ContactsView(
            model: ContactsModel(client: .fixture(rosters: [
                AccountContacts(account: Fixtures.account, contacts: Fixtures.contacts),
                AccountContacts(account: "me@work.example.com", contacts: [Contact(jid: "boss@work.example.com", name: "Bea Boss", presence: .busy)])
            ])),
            selection: .constant(nil)
        )
    }
}

#Preview("No contacts") {
    NavigationStack {
        ContactsView(model: ContactsModel(client: .fixture(rosters: [AccountContacts(account: Fixtures.account, contacts: [])], requests: [])), selection: .constant(nil))
    }
}

/// The roster groups a contact is in: every known group with a tick, and a new one.
private struct GroupsSheet: View {
    let contact: Contact
    let known: [String]
    let onSave: ([String]) -> Void
    @State private var chosen: Set<String>
    @State private var newGroup = ""
    @Environment(\.dismiss) private var dismiss

    init(contact: Contact, known: [String], onSave: @escaping ([String]) -> Void) {
        (self.contact, self.known, self.onSave) = (contact, known, onSave)
        _chosen = State(initialValue: Set(contact.groups))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Array(Set(known).union(chosen)).sorted(), id: \.self) { group in
                        Toggle(isOn: Binding(get: { chosen.contains(group) }, set: { on in
                            if on { chosen.insert(group) } else { chosen.remove(group) }
                        })) { Text(verbatim: group) }
                    }
                }
                Section {
                    HStack {
                        TextField(text: $newGroup) { Text("New Group", bundle: .module) }
                            .onSubmit(add)
                        Button(action: add) { Text("Add", bundle: .module) }
                            .disabled(newGroup.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text("Groups", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onSave(Array(chosen))
                        dismiss()
                    } label: { Text("Save", bundle: .module) }
                    .accessibilityIdentifier("contacts.groups.save")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 360)
        #endif
    }

    private func add() {
        let name = newGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        chosen.insert(name)
        newGroup = ""
    }
}
