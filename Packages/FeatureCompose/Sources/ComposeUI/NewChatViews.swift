import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ComposeCore
import SwiftUI

/// New chat, as Signal has it: New Group, Add Contact and Join Group on
/// top, the people asking to be contacts, then the account's contacts by
/// letter with an index, searched by name or address; a typed address that
/// is no contact can be written to at once. A chosen chat goes out through
/// `onOpenChat` and the sheet closes.
public struct NewChatView: View {
    @State private var model: NewChatModel
    @State private var requests: ContactRequestsModel
    @State private var path: [Route] = []
    @Environment(\.dismiss) private var dismiss
    let onOpenChat: (ChatID) -> Void

    enum Route: Hashable {
        case addContact(String), joinGroup(String), newGroup(String), findPeople(String), requests
    }

    public init(model: NewChatModel, onOpenChat: @escaping (ChatID) -> Void) {
        _model = State(initialValue: model)
        _requests = State(initialValue: ContactRequestsModel(client: model.client))
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            List {
                if model.showsAccounts, let account = model.account {
                    Section {
                        Picker(selection: Binding(get: { account }, set: { picked in Task { await model.choose(account: picked) } })) {
                            ForEach(model.accounts) { Text(verbatim: $0.jid).tag($0.jid) }
                        } label: {
                            Text("Account", bundle: .module)
                        }
                        .accessibilityIdentifier("compose.account")
                    }
                }
                if let account = model.account {
                    Section {
                        NavigationLink(value: Route.newGroup(account)) { action("New Group", "person.2") }
                            .accessibilityIdentifier("compose.newGroup")
                        NavigationLink(value: Route.addContact(account)) { action("Add Contact", "person.badge.plus") }
                            .accessibilityIdentifier("compose.addContact")
                        NavigationLink(value: Route.joinGroup(account)) { action("Join Group", "rectangle.stack.badge.person.crop") }
                            .accessibilityIdentifier("compose.joinGroup")
                        NavigationLink(value: Route.findPeople(account)) { action("Find People", "magnifyingglass") }
                            .accessibilityIdentifier("compose.findPeople")
                        if !requests.requests.isEmpty {
                            NavigationLink(value: Route.requests) {
                                action("Contact Requests", "person.crop.circle.badge.questionmark")
                                    .badge(requests.requests.count)
                            }
                            .accessibilityIdentifier("compose.requests")
                        }
                    }
                }
                if let offer = model.addressOffer {
                    Section {
                        Button { open(model.chat(with: offer)) } label: {
                            PeerRow(Text(verbatim: offer), subtitle: Text("Write to this address", bundle: .module), avatar: Avatar(name: offer, jid: offer))
                        }
                        .accessibilityIdentifier("compose.writeTo")
                    }
                }
                ForEach(model.sections) { section in
                    Section {
                        ForEach(section.items) { contact in
                            Button { open(model.chat(with: contact.jid)) } label: { ContactRow(contact: contact) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("compose.contact.\(contact.jid)")
                        }
                    } header: {
                        Text(verbatim: section.letter)
                    }
                    .sectionIndex(section.letter)
                }
                // Under the actions, not over them.
                if model.isLoaded, model.sections.isEmpty, model.addressOffer == nil {
                    Section {
                        if model.query.isEmpty {
                            ContentUnavailableView {
                                Label { Text("No contacts yet", bundle: .module) } icon: { Image(systemName: "person.2") }
                            } description: {
                                Text("Add a contact by their address, or search for one.", bundle: .module)
                            }
                        } else {
                            ContentUnavailableView.search(text: model.query)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .sectionIndexShown()
            .searchable(text: $model.query, prompt: Text("Name or address", bundle: .module))
            .navigationTitle(Text("New Chat", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                        .accessibilityIdentifier("compose.close")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .addContact(let account):
                    AddContactView(model: AddContactModel(client: model.client, account: account, address: model.query), onDone: open)

                case .joinGroup(let account):
                    JoinGroupView(model: JoinGroupModel(client: model.client, account: account, address: Address.room(model.query) == nil ? "" : model.query), onDone: open)

                case .newGroup(let account):
                    NewGroupMembersView(model: NewGroupModel(client: model.client, account: account), onDone: open)

                case .requests:
                    ContactRequestsView(model: requests, onOpenChat: open)

                case .findPeople(let account):
                    FindPeopleView(model: FindPeopleModel(client: model.client, account: account)) { open(ChatID(account: account, jid: $0)) }
                }
            }
            .task { await model.load() }
            .task { await requests.watch() }
            .alert(Text("Not loaded", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
            } message: {
                Text(verbatim: model.error ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        Label { Text(title, bundle: .module) } icon: { Image(systemName: symbol) }
    }

    private func open(_ chat: ChatID?) {
        guard let chat else { return }
        dismiss()
        onOpenChat(chat)
    }
}

/// A contact: picture with presence, name, their status or address.
struct ContactRow: View {
    let contact: Contact

    var body: some View {
        PeerRow(
            Text(verbatim: contact.name.isEmpty ? contact.jid : contact.name),
            subtitle: contact.status?.isEmpty == false ? Text(verbatim: contact.status ?? "") : addressLine(contact.jid, under: contact.name.isEmpty ? contact.jid : contact.name),
            avatar: Avatar(name: contact.name.isEmpty ? contact.jid : contact.name, jid: contact.jid, presence: contact.presence)
        ) {
            if contact.blocked { Tag(Text("Blocked", bundle: .module), style: .tinted(.negative)) }
        }
        .contentShape(Rectangle())
    }
}

/// Add contact: the address, looked up once the typing stops (its server
/// must answer), and a name, which their published one stands in for.
struct AddContactView: View {
    @State private var model: AddContactModel
    let onDone: (ChatID) -> Void

    init(model: AddContactModel, onDone: @escaping (ChatID) -> Void) {
        _model = State(initialValue: model)
        self.onDone = onDone
    }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                TextField(text: $model.address, prompt: Text("name@example.org, @username or phone", bundle: .module)) { Text("Address", bundle: .module) }
                    .modifier(AddressInput())
                    .labeled(Text("Address", bundle: .module))
                    .accessibilityIdentifier("compose.add.address")
                TextField(text: $model.name, prompt: model.suggestedName.map { Text(verbatim: $0) } ?? Text("Optional", bundle: .module)) {
                    Text("Name", bundle: .module)
                }
                .labeled(Text("Name", bundle: .module))
                .accessibilityIdentifier("compose.add.name")
            } footer: {
                VStack(alignment: .leading, spacing: Space.tight) {
                    checkLine
                    Text("They are asked to share their status with you; you can write to them right away.", bundle: .module)
                }
            }
            Section {
                ScanCodeButton { code in Task { if let chat = await model.use(code) { onDone(chat) } } }
                NavigationLink { InviteView(account: model.account, client: model.client) } label: {
                    Label { Text("Invite with a Link", bundle: .module) } icon: { Image(systemName: "qrcode") }
                }
                .accessibilityIdentifier("compose.add.invite")
            } footer: {
                Text("Their code or invitation link adds you to each other at once.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Add Contact", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                ConfirmButton(Text("Add", bundle: .module)) {
                    Task { if let chat = await model.save() { onDone(chat) } }
                }
                .disabled(!model.canSave)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("compose.add.save")
            }
        }
        .task(id: model.address) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await model.lookUp()
        }
        .invitationPrompt($model.invitation) { invitation in
            Task { if let chat = await model.accept(invitation) { onDone(chat) } }
        }
        .alert(Text("Not added", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }

    @ViewBuilder private var checkLine: some View {
        if !model.address.isEmpty, model.jid == nil, model.check == .none {
            EmptyView()
        } else {
            switch model.check {
            case .none: EmptyView()
            case .checking: Text("Looking them up…", bundle: .module)
            case .found(let name?): Text("Found: \(name)", bundle: .module).foregroundStyle(.positive)
            case .found(nil): Text("Their server answers.", bundle: .module).foregroundStyle(.positive)
            case .reached(let network): Text("\(model.jid ?? "") on \(network)", bundle: .module).foregroundStyle(.positive)
            case .failed(let why) where model.resolved == nil && Address.person(model.address) == nil:
                Text(verbatim: why).foregroundStyle(.negative)
            case .failed(let why): Text("Their server cannot be reached: \(why)", bundle: .module).foregroundStyle(.negative)
            }
        }
    }
}

/// Add Contact in a sheet of its own, for the contacts tab: the contact
/// added goes out through `onDone` and the sheet closes.
public struct AddContactSheet: View {
    let client: ComposeClient
    let account: String
    var address = ""
    var name = ""
    let onDone: (ChatID) -> Void
    @Environment(\.dismiss) private var dismiss

    /// `address` and `name` come filled in from a shared contact's card.
    public init(client: ComposeClient, account: String, address: String = "", name: String = "", onDone: @escaping (ChatID) -> Void) {
        (self.client, self.account, self.address, self.name, self.onDone) = (client, account, address, name, onDone)
    }

    public var body: some View {
        NavigationStack {
            // The view keeps the first model it is given; a redraw's new one is dropped.
            AddContactView(model: AddContactModel(client: client, account: account, address: address, name: name)) { chat in
                dismiss()
                onDone(chat)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                        .accessibilityIdentifier("compose.add.close")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }
}

/// Join group: the address or link, the room's own description, the nick,
/// a password when it wants one, and the service's directory.
struct JoinGroupView: View {
    @State private var model: JoinGroupModel
    let onDone: (ChatID) -> Void

    init(model: JoinGroupModel, onDone: @escaping (ChatID) -> Void) {
        _model = State(initialValue: model)
        self.onDone = onDone
    }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                TextField(text: $model.address, prompt: Text(verbatim: "room@conference.example.org")) { Text("Address or link", bundle: .module) }
                    .modifier(AddressInput())
                    .accessibilityIdentifier("compose.join.address")
                    .labeled(Text("Address or link", bundle: .module))
            } footer: {
                if !model.address.isEmpty, model.room == nil {
                    Text("That is not a group address.", bundle: .module).foregroundStyle(.negative)
                }
            }
            if let preview = model.preview {
                Section {
                    VStack(alignment: .leading, spacing: Space.tight) {
                        Text(verbatim: preview.name.isEmpty ? preview.jid : preview.name).font(.headline)
                        if !preview.description.isEmpty { Text(verbatim: preview.description) }
                        Text(verbatim: flags(preview)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                TextField(text: $model.nick) { Text("Nickname", bundle: .module) }
                    .accessibilityIdentifier("compose.join.nick")
                if model.needsPassword {
                    SecureField(text: $model.password) { Text("Password", bundle: .module) }
                }
            }
            directory
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Join Group", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                ConfirmButton(Text("Join", bundle: .module)) {
                    Task { if let chat = await model.join() { onDone(chat) } }
                }
                .disabled(!model.canJoin)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("compose.join.join")
            }
        }
        .task { await model.start() }
        .task(id: model.room) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await model.lookUp()
        }
        .alert(Text("Not joined", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }

    private var directory: some View {
        @Bindable var model = model
        return Section {
            HStack {
                TextField(text: $model.service) { Text("Service", bundle: .module) }
                    .modifier(AddressInput())
                Button { Task { await model.browse() } } label: { Text("Browse", bundle: .module) }
                    .disabled(model.service.isEmpty || model.isBrowsing)
                    .accessibilityIdentifier("compose.join.browse")
            }
            if model.isBrowsing { ProgressView() }
            if let why = model.browseError {
                Text("Could not list the groups: \(why)", bundle: .module).foregroundStyle(.secondary)
            } else if model.rooms?.isEmpty == true {
                Text("That service lists no groups.", bundle: .module).foregroundStyle(.secondary)
            }
            ForEach(model.rooms ?? []) { room in
                Button { model.pick(room) } label: {
                    PeerRow(Text(verbatim: room.name.isEmpty ? room.jid : room.name), subtitle: addressLine(room.jid, under: room.name.isEmpty ? room.jid : room.name), avatar: Avatar(name: room.name.isEmpty ? room.jid : room.name, jid: room.jid, shape: .room)) {
                        if let count = room.occupants { Text("\(count) people", bundle: .module).font(.footnote).foregroundStyle(.secondary) }
                        if model.room == room.jid { SelectionMark(true) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Directory", bundle: .module)
        }
    }

    private func flags(_ preview: RoomPreview) -> String {
        var parts: [String] = []
        if let count = preview.occupants { parts.append(String(localized: "\(count) people", bundle: .module)) }
        if preview.passwordProtected { parts.append(String(localized: "password", bundle: .module)) }
        if preview.membersOnly { parts.append(String(localized: "members only", bundle: .module)) }
        if preview.archived { parts.append(String(localized: "history kept", bundle: .module)) }
        return parts.joined(separator: " · ")
    }
}

/// New group, first step: whom to add, ticked, the chosen in a strip on top.
struct NewGroupMembersView: View {
    @State private var model: NewGroupModel
    let onDone: (ChatID) -> Void

    init(model: NewGroupModel, onDone: @escaping (ChatID) -> Void) {
        _model = State(initialValue: model)
        self.onDone = onDone
    }

    var body: some View {
        @Bindable var model = model
        List {
            if !model.chosen.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.small) {
                            ForEach(model.chosen) { contact in
                                let name = contact.name.isEmpty ? contact.jid : contact.name
                                Button { model.toggle(contact) } label: {
                                    HStack(spacing: Space.tight) {
                                        Text(verbatim: name)
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .accessibilityLabel(Text("Remove \(name)", bundle: .module))
                            }
                        }
                    }
                }
            }
            ForEach(model.sections) { section in
                Section {
                    ForEach(section.items) { contact in
                        Button { model.toggle(contact) } label: {
                            HStack {
                                ContactRow(contact: contact)
                                SelectionMark(model.isSelected(contact))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.isSelected(contact) ? .isSelected : [])
                        .accessibilityIdentifier("compose.member.\(contact.jid)")
                    }
                } header: {
                    Text(verbatim: section.letter)
                }
                .sectionIndex(section.letter)
            }
        }
        .sectionIndexShown()
        .searchable(text: $model.query, prompt: Text("Name or address", bundle: .module))
        .navigationTitle(Text("Add Members", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                NavigationLink {
                    NewGroupDetailsView(model: model, onDone: onDone)
                } label: {
                    Text("Next", bundle: .module)
                }
                .accessibilityIdentifier("compose.group.next")
            }
        }
        .task { await model.load() }
    }
}

/// New group, second step: the picture, the name, a description, the kind,
/// encryption for a private group, a channel's address, the nick.
struct NewGroupDetailsView: View {
    let model: NewGroupModel
    let onDone: (ChatID) -> Void
    @State private var created: CreatedGroup?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                HStack {
                    Spacer()
                    EditableAvatar(
                        Avatar(name: model.name.isEmpty ? "?" : model.name, jid: model.name, image: model.avatar.flatMap(Image.init(data:)), shape: .room),
                        size: AvatarSize.profile,
                        onPick: { model.avatar = $0 },
                        onRemove: model.avatar == nil ? nil : { model.avatar = nil }
                    )
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            Section {
                TextField(text: $model.name) { Text("Group name", bundle: .module) }
                    .accessibilityIdentifier("compose.group.name")
                TextField(text: $model.details, axis: .vertical) { Text("Description", bundle: .module) }
                    .lineLimit(1 ... 4)
            }
            Section {
                Picker(selection: $model.kind) {
                    Text("Private group", bundle: .module).tag(NewGroup.Kind.privateGroup)
                    Text("Public channel", bundle: .module).tag(NewGroup.Kind.publicChannel)
                } label: {
                    Text("Kind", bundle: .module)
                }
                .accessibilityIdentifier("compose.group.kind")
                if model.kind == .privateGroup {
                    Toggle(isOn: $model.encrypted) { Text("End-to-end encryption", bundle: .module) }
                        .accessibilityIdentifier("compose.group.encrypted")
                } else {
                    TextField(text: $model.localpart, prompt: Text(verbatim: "weekend-walks")) { Text("Address", bundle: .module) }
                        .modifier(AddressInput())
                        .accessibilityIdentifier("compose.group.address")
                        .labeled(Text("Address", bundle: .module))
                }
            } footer: {
                model.kind == .privateGroup
                    ? Text("Only invited people can join, and members see each other's addresses.", bundle: .module)
                    : Text("Anyone can find and join it. End-to-end encryption is not available, and only moderators see addresses.", bundle: .module)
            }
            Section {
                TextField(text: $model.nick) { Text("Your nickname", bundle: .module) }
            } footer: {
                if !model.chosen.isEmpty {
                    Text("\(model.chosen.count) people will be invited.", bundle: .module)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.isCreating)
        .navigationTitle(Text("New Group", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if model.isCreating {
                    ProgressView().controlSize(.small)
                } else {
                    ConfirmButton(Text("Create", bundle: .module)) {
                        Task {
                            guard let group = await model.create() else { return }
                            if group.notes.isEmpty { onDone(ChatID(account: model.account, jid: group.room)) } else { created = group }
                        }
                    }
                    .disabled(!model.canCreate)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("compose.group.create")
                }
            }
        }
        .alert(Text("Not created", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .alert(Text("The group is made", bundle: .module), isPresented: Binding(get: { created != nil }, set: { if !$0 { created = nil } }), presenting: created) { group in
            Button { onDone(ChatID(account: model.account, jid: group.room)) } label: { Text("Open", bundle: .module) }
        } message: { group in
            Text(verbatim: group.notes.joined(separator: "\n"))
        }
    }
}

// MARK: Platform pieces

/// An address field: no capitals, no corrections, the email keyboard.
struct AddressInput: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        content.autocorrectionDisabled()
        #endif
    }
}

#Preview("New chat") {
    NewChatView(model: NewChatModel(client: .fixture())) { _ in }
}

#Preview("New group") {
    NavigationStack {
        NewGroupMembersView(model: NewGroupModel(client: .fixture(), account: Fixtures.account)) { _ in }
    }
}

/// Our invitation (XEP-0379): a code and a link, good once; whoever follows
/// it and we are in each other's contacts, both seeing the other's status.
private struct InviteView: View {
    let account: String
    let client: ComposeClient
    @State private var link: String?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if let link {
                    QRCodeView(link)
                        .frame(maxWidth: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Invitation code", bundle: .module))
                    ShareLink(item: link) { Label { Text("Share Link", bundle: .module) } icon: { Image(systemName: "square.and.arrow.up") } }
                } else if let problem {
                    Text(verbatim: problem).foregroundStyle(.negative)
                } else {
                    HStack { ProgressView(); Text("Making an invitation…", bundle: .module) }
                }
            } footer: {
                Text("They scan the code or open the link in their app; you are added to each other's contacts. It works once.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Invite with a Link", bundle: .module))
        .task {
            do { link = try await client.invite(account) } catch { problem = error.localizedDescription }
        }
    }
}

/// The server's people directory: a name, a phone number or a personal code;
/// a tap opens a chat with whom it found.
private struct FindPeopleView: View {
    @State private var model: FindPeopleModel
    let onPick: (String) -> Void

    init(model: FindPeopleModel, onPick: @escaping (String) -> Void) {
        _model = State(initialValue: model)
        self.onPick = onPick
    }

    var body: some View {
        @Bindable var model = model
        List {
            if model.isSearching {
                HStack { ProgressView(); Text("Searching…", bundle: .module) }
            } else if let error = model.error {
                Text(verbatim: error).foregroundStyle(.negative)
            } else if model.searched, model.hits.isEmpty {
                Text("Nobody found.", bundle: .module).foregroundStyle(.secondary)
            }
            ForEach(model.hits) { hit in
                Button { onPick(hit.jid) } label: {
                    PeerRow(Text(verbatim: hit.name.isEmpty ? hit.jid : hit.name), subtitle: hit.name.isEmpty ? nil : Text(verbatim: hit.jid), avatar: Avatar(name: hit.name, jid: hit.jid))
                }
                .buttonStyle(.plain)
            }
        }
        .searchable(text: $model.query, prompt: Text("Name, phone or personal code", bundle: .module))
        .onSubmit(of: .search) { Task { await model.search() } }
        .navigationTitle(Text("Find People", bundle: .module))
    }
}

extension View {
    /// The question an invitation link or code waits on (#18, #26), and
    /// what Add sends: a request to see their status, and the approval of
    /// theirs to see ours should it come within libtacky's `EXPECT_TTL`
    /// (roster.tcl, 7 days) of it, without asking again (#28).
    public func invitationPrompt(_ invitation: Binding<Invitation?>, onAdd: @escaping (Invitation) -> Void) -> some View {
        alert(
            Text("Add \(invitation.wrappedValue?.inviter ?? "") to your contacts?", bundle: .module),
            isPresented: Binding(get: { invitation.wrappedValue != nil }, set: { if !$0 { invitation.wrappedValue = nil } }),
            presenting: invitation.wrappedValue
        ) { pending in
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button { onAdd(pending) } label: { Text("Add", bundle: .module) }
        } message: { _ in
            Text("They are asked to share their status with you, and if they ask to see yours within 7 days, that is approved without asking you again. They can message and call you.", bundle: .module)
        }
    }
}
