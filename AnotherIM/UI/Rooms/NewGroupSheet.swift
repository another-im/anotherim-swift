import PhotosUI
import SwiftUI
import UIKit

/// The account's contacts ticked to invite, as a form sheet: Cancel, the title, Invite once someone is ticked.
struct ContactPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let owner: BareJID
    let title: String
    var excluded: Set<String> = []
    var note: String?
    let onDone: ([String]) -> Void

    @State private var selected: Set<String> = []

    var body: some View {
        NavigationStack {
            ContactPickerList(owner: owner, excluded: excluded, selected: $selected, note: note)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: .globalCancel)) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Rooms.invite.send", defaultValue: "Invite")) {
                            onDone(Array(selected).sorted())
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .disabled(selected.isEmpty)
                    }
                }
        }
        .tint(SharedStyle.Colors.Elements.active)
    }
}

/// The roster with the system's search and a tick a row; the people ticked as removable capsules on top.
struct ContactPickerList: View {
    @EnvironmentObject private var env: AppEnvironment
    let owner: BareJID
    let excluded: Set<String>
    @Binding var selected: Set<String>
    var note: String?

    @State private var contacts: [RosterItem] = []
    @State private var query = ""
    @State private var isLoading = true

    var body: some View {
        List {
            if let note {
                Section {
                    KitSectionNote(text: note)
                }
            }
            if !selected.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: SharedStyle.Space.x6) {
                            ForEach(Array(selected).sorted(), id: \.self) { jid in
                                chosen(jid)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: SharedStyle.Space.x8, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x8, trailing: SharedStyle.Space.x16))
                }
            }
            Section {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if filtered.isEmpty {
                    SettingsQuietRow(text: String(localized: "Rooms.contacts.none", defaultValue: "No contacts to pick"))
                }
                ForEach(filtered) { contact in
                    row(contact)
                }
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .searchable(text: $query)
        .task {
            guard let api = try? env.api() else { return }
            let roster = (try? await api.rosterGet(owner.rawValue)) ?? []
            contacts = roster
                .filter { !$0.jid.isEmpty && $0.jid.contains("@") && !excluded.contains($0.jid.lowercased()) && $0.jid.lowercased() != owner.rawValue }
                .sorted { name(of: $0.jid, in: roster).localizedCaseInsensitiveCompare(name(of: $1.jid, in: roster)) == .orderedAscending }
            isLoading = false
        }
    }

    private func chosen(_ jid: String) -> some View {
        Button {
            selected.remove(jid)
        } label: {
            HStack(spacing: SharedStyle.Space.x4) {
                Text(name(of: jid))
                    .lineLimit(1)
                Image(systemName: "xmark.circle.fill")
                    .accessibilityHidden(true)
            }
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .padding(SharedStyle.Label.pill)
            .background(SharedStyle.Colors.Elements.active.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityHint(String(localized: "Rooms.contacts.untick", defaultValue: "Removes them from the people picked"))
    }

    private func row(_ contact: RosterItem) -> some View {
        let isOn = selected.contains(contact.jid)
        return KitNavigationRow {
            if isOn {
                selected.remove(contact.jid)
            } else {
                selected.insert(contact.jid)
            }
        } label: {
            KitRow(title: name(of: contact.jid), subtitle: contact.jid) {
                if let jid = try? BareJID(contact.jid) {
                    KitAvatar(avatars: env.avatars, jid: jid, account: owner, size: .small, name: name(of: contact.jid))
                }
            } trailing: {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(SharedStyle.Fonts.title3)
                    .foregroundStyle(isOn ? SharedStyle.Colors.Elements.active : Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var filtered: [RosterItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return contacts }
        return contacts.filter { $0.jid.lowercased().contains(needle) || $0.name.lowercased().contains(needle) }
    }

    private func name(of jid: String) -> String {
        name(of: jid, in: contacts)
    }

    private func name(of jid: String, in list: [RosterItem]) -> String {
        if let item = list.first(where: { $0.jid == jid }), !item.name.isEmpty { return item.name }
        return jid.split(separator: "@").first.map(String.init) ?? jid
    }
}

/// New group (GROUPCHATS-SPEC.md §5.2) as a form sheet in two steps: the people first (Skip or Next), then the
/// picture and the name, the kind, the details; Create runs `RoomCreator`, its step on a card over the form.
struct NewGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment

    /// with the account and the new group's address once it exists
    let onCreated: (BareJID, BareJID) -> Void

    @State private var accounts: [BareJID] = []
    @State private var owner: BareJID?
    @State private var step = 0
    @State private var invitees: Set<String> = []
    @State private var name = ""
    @State private var details = ""
    @State private var preset: RoomPreset = .privateGroup
    @State private var localpart = ""
    @State private var service = ""
    @State private var nick = ""
    @State private var password = ""
    @State private var avatarItem: PhotosPickerItem?
    @State private var avatar: Data?
    @State private var progress: RoomCreationStep?
    @StateObject private var steps = CreationSteps()
    @State private var error: String?
    @State private var report: String?
    @State private var createdRoom: BareJID?

    var body: some View {
        NavigationStack {
            Group {
                if let owner, step == 0 {
                    ContactPickerList(owner: owner, excluded: [], selected: $invitees)
                } else {
                    detailsForm
                }
            }
            .navigationTitle(String(localized: "Rooms.new.title", defaultValue: "New group"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .overlay {
                if let progress {
                    VStack(spacing: SharedStyle.Space.x12) {
                        ProgressView()
                        Text(text(of: progress))
                            .font(SharedStyle.Fonts.subheadline)
                            .multilineTextAlignment(.center)
                    }
                    .padding(SharedStyle.Space.x20)
                    .kitGlass(in: RoundedRectangle(cornerRadius: SharedStyle.Radius.panel, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
            .alert(String(localized: .globalError), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(.globalOk, role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .alert(String(localized: "Rooms.new.created", defaultValue: "Group created"), isPresented: Binding(get: { report != nil }, set: { if !$0 { finish() } })) {
                Button(.globalOk, role: .cancel) { finish() }
            } message: {
                Text(report ?? "")
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .interactiveDismissDisabled(progress != nil)
        .onChange(of: steps.step) { _, step in
            if progress != nil, let step { progress = step }
        }
        .task { await loadAccounts() }
        .onChange(of: avatarItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    avatar = RoomPicture.png(from: data)
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if step == 0 {
                Button(String(localized: .globalCancel)) { dismiss() }
            } else {
                Button(String(localized: "Rooms.new.back", defaultValue: "Back")) { step = 0 }
                    .disabled(progress != nil)
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if step == 0 {
                Button(invitees.isEmpty ? String(localized: "Rooms.new.skip", defaultValue: "Skip") : String(localized: "Rooms.new.next", defaultValue: "Next")) { step = 1 }
                    .fontWeight(.semibold)
                    .disabled(owner == nil)
            } else {
                Button(String(localized: "Rooms.new.create", defaultValue: "Create")) { create() }
                    .fontWeight(.semibold)
                    .disabled(!canCreate)
            }
        }
    }

    private var detailsForm: some View {
        Form {
            if accounts.count > 1 {
                Section {
                    accountPicker
                }
            }
            Section {
                // made here: the picker's label is drawn off the main actor, where the sheet's state cannot be read
                let preview = avatar.flatMap { AvatarService.sourceImage($0) }.map { Image(uiImage: $0) }
                HStack(spacing: SharedStyle.Space.x12) {
                    PhotosPicker(selection: $avatarItem, matching: .images) {
                        Group {
                            if let preview {
                                preview.resizable().scaledToFill()
                            } else {
                                KitGlyphAvatar(systemImage: "camera", size: .medium)
                            }
                        }
                        .frame(width: SharedStyle.Fonts.element(SharedListRowIconSize.medium.size), height: SharedStyle.Fonts.element(SharedListRowIconSize.medium.size))
                        .clipShape(Circle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Rooms.avatar.change", defaultValue: "Change the group's picture"))
                    TextField(String(localized: "Rooms.new.name", defaultValue: "Group name"), text: $name)
                        .font(SharedStyle.Fonts.body)
                }
                TextField(String(localized: "Rooms.new.description", defaultValue: "Description (optional)"), text: $details, axis: .vertical)
                    .font(SharedStyle.Fonts.body)
            }
            KitSection(note: preset == .privateGroup
                ? String(localized: "Rooms.new.private.footer", defaultValue: "Invite only. End-to-end encrypted; members see each other’s addresses")
                : String(localized: "Rooms.new.channel.footer", defaultValue: "Anyone can find and join. No end-to-end encryption; only moderators see addresses")) {
                KitSegments(items: [
                    (id: RoomPreset.privateGroup, title: String(localized: "Rooms.new.private", defaultValue: "Private group")),
                    (id: RoomPreset.publicChannel, title: String(localized: "Rooms.new.channel", defaultValue: "Public channel"))
                ], selection: $preset)
                .accessibilityLabel(String(localized: "Rooms.new.kind", defaultValue: "Kind"))
                if preset == .publicChannel {
                    TextField(String(localized: "Rooms.new.address", defaultValue: "Address, e.g. news"), text: $localpart)
                        .font(SharedStyle.Fonts.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            KitSection(title: String(localized: "Rooms.new.advanced", defaultValue: "Advanced")) {
                TextField(String(localized: "Rooms.new.service", defaultValue: "Service (found automatically)"), text: $service)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $nick)
                SecureField(String(localized: "Rooms.new.password", defaultValue: "Password (optional)"), text: $password)
            }
            .font(SharedStyle.Fonts.body)
            if !invitees.isEmpty {
                Section {
                    SettingsQuietRow(text: String(localized: "Rooms.new.inviting", defaultValue: "\(invitees.count) people will be invited"))
                }
            }
        }
        .listSectionSpacing(.compact)
        .disabled(progress != nil)
    }

    private var accountPicker: some View {
        let current = owner ?? accounts[0]
        return KitPickerRow(
            title: String(localized: "Rooms.account", defaultValue: "Account"),
            value: current.rawValue,
            selection: Binding(get: { current }, set: { owner = $0 }),
            leading: { KitAvatar(avatars: env.avatars, jid: current, account: current, size: .extraSmall) },
            options: {
                ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
            }
        )
    }

    private var canCreate: Bool {
        guard progress == nil, owner != nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if preset == .publicChannel {
            return RoomAddress.isValidLocalpart(localpart.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return true
    }

    private func loadAccounts() async {
        let records = (try? await env.accounts()) ?? []
        accounts = records.filter(\.enabled).map(\.bareJID)
        owner = owner ?? accounts.first
        if nick.isEmpty, let owner, let api = try? env.api() {
            let stored = (try? await api.bookmarksDefaultNick(owner.rawValue)) ?? ""
            nick = stored.isEmpty ? (owner.localpart ?? "") : stored
        }
    }

    private func create() {
        guard let owner, let runtime = try? env.xmppRuntime(), let api = try? env.api() else { return }
        let request = RoomCreationRequest(
            account: owner.rawValue,
            preset: preset,
            name: name,
            description: details,
            localpart: preset == .publicChannel ? localpart.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            service: service.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : service,
            nick: nick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (owner.localpart ?? "me") : nick,
            password: password.isEmpty ? nil : password,
            avatar: avatar,
            invitees: Array(invitees).sorted()
        )
        // the creator waits for its room's `muc Created` alone
        let creator = RoomCreator(api: api, events: {
            await runtime.events { event in
                if case .room(.created) = event.kind { return true }
                return false
            }
        })
        progress = .findingService
        let steps = self.steps
        Task {
            do {
                let outcome = try await creator.create(request) { step in
                    steps.step = step
                }
                progress = nil
                createdRoom = try? BareJID(outcome.room)
                var lines: [String] = []
                if !outcome.failedInvites.isEmpty {
                    lines.append(String(localized: "Rooms.new.notInvited", defaultValue: "Not invited:"))
                    lines += outcome.failedInvites.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
                }
                lines += outcome.warnings
                if lines.isEmpty {
                    finish()
                } else {
                    report = lines.joined(separator: "\n")
                }
            } catch {
                progress = nil
                self.error = (error as? LocalizedError)?.errorDescription ?? XMPPError.from(error).message
            }
        }
    }

    private func finish() {
        report = nil
        guard let owner, let room = createdRoom else { return }
        dismiss()
        onCreated(owner, room)
    }

    private func text(of step: RoomCreationStep) -> String {
        switch step {
        case .findingService: String(localized: "Rooms.new.step.service", defaultValue: "Finding the group service…")
        case .creating: String(localized: "Rooms.new.step.creating", defaultValue: "Creating the group…")
        case .configuring: String(localized: "Rooms.new.step.configuring", defaultValue: "Setting it up…")
        case .saving: String(localized: "Rooms.new.step.saving", defaultValue: "Saving it to your devices…")
        case .inviting(let done, let total): String(localized: "Rooms.new.step.inviting", defaultValue: "Inviting (\(done) of \(total))…")
        }
    }
}

/// Join a group (§5.3) as a form sheet: an address or `xmpp:` link, what the group says it is, the nick and the
/// password, and a service's directory to pick from. The join of a plain group as it was; the rooms-with-channels
/// side asks the group first and says its refusal (`RoomJoin`).
struct JoinRoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment

    var initialAddress = ""
    /// a link's: its password, and the account it acts from (`XMPPLinkPresenter`)
    var initialPassword: String?
    var initialOwner: BareJID?
    let onJoined: (BareJID, BareJID) -> Void

    @State private var accounts: [BareJID] = []
    @State private var owner: BareJID?
    @State private var address = ""
    @State private var nick = ""
    @State private var password = ""
    @State private var preview: TackyTypes.MucRoomInfo?
    @State private var previewTask: Task<Void, Never>?
    @State private var service = ""
    @State private var directory: [DiscoveredRoom]?
    @State private var directoryNote: String?
    @State private var isBrowsing = false

    var body: some View {
        KitFormSheet(
            title: String(localized: "Rooms.join.title", defaultValue: "Join a group"),
            confirmTitle: String(localized: "Rooms.gate.join", defaultValue: "Join"),
            canConfirm: parsed != nil && owner != nil && !nick.trimmingCharacters(in: .whitespaces).isEmpty,
            onCancel: { dismiss() },
            onConfirm: join,
            content: { formContent }
        )
        .task { await load() }
        .onChange(of: address) { _, _ in schedulePreview() }
    }

    @ViewBuilder
    private var formContent: some View {
        if accounts.count > 1 {
            Section {
                let current = owner ?? accounts[0]
                KitPickerRow(
                    title: String(localized: "Rooms.account", defaultValue: "Account"),
                    value: current.rawValue,
                    selection: Binding(get: { current }, set: { owner = $0 }),
                    leading: { KitAvatar(avatars: env.avatars, jid: current, account: current, size: .extraSmall) },
                    options: {
                        ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                )
            }
        }
        Section {
            TextField(String(localized: "Rooms.join.address", defaultValue: "room@conference.example.org or xmpp: link"), text: $address)
                .font(SharedStyle.Fonts.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
            if !address.isEmpty, parsed == nil {
                KitFormError(text: String(localized: "Rooms.join.invalid", defaultValue: "That is not a group address"))
            }
        }
        if let preview {
            Section {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text(preview.name?.isEmpty == false ? preview.name ?? "" : preview.jid)
                        .font(SharedStyle.Fonts.headline)
                    if let description = preview.description, !description.isEmpty {
                        Text(description)
                            .font(SharedStyle.Fonts.subheadline)
                    }
                    Text(flags(of: preview))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .accessibilityElement(children: .combine)
            }
        }
        Section {
            TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $nick)
            if preview?.passwordProtected == true || parsed?.password != nil || !password.isEmpty {
                SecureField(String(localized: "Rooms.join.password", defaultValue: "Password"), text: $password)
            }
        }
        .font(SharedStyle.Fonts.body)
        directorySection
    }

    private var directorySection: some View {
        KitSection(title: String(localized: "Rooms.directory", defaultValue: "Directory"), note: directoryNote) {
            HStack(spacing: SharedStyle.Space.x8) {
                TextField(String(localized: "Rooms.new.service", defaultValue: "Service"), text: $service)
                    .font(SharedStyle.Fonts.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if isBrowsing {
                    ProgressView()
                } else {
                    Button(String(localized: "Rooms.directory.browse", defaultValue: "Browse"), action: browse)
                        .buttonStyle(.borderless)
                        .font(SharedStyle.Fonts.body.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .disabled(service.isEmpty)
                }
            }
            ForEach(directory ?? []) { room in
                KitNavigationRow {
                    address = room.jid
                } label: {
                    KitRow(
                        title: room.name.isEmpty ? room.jid : room.name,
                        subtitle: room.name.isEmpty ? nil : room.jid,
                        value: room.occupants.map { String($0) }
                    ) {
                        KitGlyphAvatar(systemImage: "person.2", seed: room.jid, size: .small)
                    } trailing: {
                        EmptyView()
                    }
                }
            }
        }
    }

    private var parsed: RoomAddress.Parsed? {
        RoomAddress.parse(address)
    }

    private func flags(of info: TackyTypes.MucRoomInfo) -> String {
        var parts: [String] = []
        if let count = info.occupants { parts.append(String(localized: "Rooms.join.people", defaultValue: "\(count) people")) }
        if info.passwordProtected { parts.append(String(localized: "Rooms.join.flag.password", defaultValue: "password")) }
        if info.membersOnly { parts.append(String(localized: "Rooms.join.flag.membersOnly", defaultValue: "members only")) }
        if info.archived { parts.append(String(localized: "Rooms.join.flag.archived", defaultValue: "history kept")) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        let records = (try? await env.accounts()) ?? []
        accounts = records.filter(\.enabled).map(\.bareJID)
        owner = owner ?? initialOwner.flatMap { accounts.contains($0) ? $0 : nil } ?? accounts.first
        if address.isEmpty { address = initialAddress }
        if password.isEmpty, let initialPassword { password = initialPassword }
        if let owner {
            service = "conference.\(owner.domain)"
            if let api = try? env.api() {
                let stored = (try? await api.bookmarksDefaultNick(owner.rawValue)) ?? ""
                if nick.isEmpty { nick = stored.isEmpty ? (owner.localpart ?? "") : stored }
            }
        }
        if let password = parsed?.password { self.password = password }
    }

    /// the group's own description, asked 400 ms after the typing stops
    private func schedulePreview() {
        previewTask?.cancel()
        preview = nil
        guard let room = parsed?.room, let owner, let api = try? env.api() else { return }
        if let password = parsed?.password { self.password = password }
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if let info = try? await api.mucRoomInfo(owner.rawValue, jid: room), info.fetched, !Task.isCancelled {
                preview = info
            }
        }
    }

    private func browse() {
        guard let owner, let api = try? env.api() else { return }
        let target = service.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        isBrowsing = true
        directoryNote = String(localized: "Rooms.directory.asking", defaultValue: "Asking \(target)…")
        Task {
            do {
                let rooms = try await api.mucDiscoverRooms(owner.rawValue, service: target)
                directory = rooms
                directoryNote = rooms.isEmpty ? String(localized: "Rooms.directory.empty", defaultValue: "That service lists no groups") : nil
            } catch {
                directory = nil
                directoryNote = String(localized: "Rooms.directory.failed", defaultValue: "Could not list the groups: \(XMPPError.from(error).message)")
            }
            isBrowsing = false
        }
    }

    private func join() {
        guard let owner, let room = parsed.flatMap({ try? BareJID($0.room) }), let api = try? env.api() else { return }
        let chosenNick = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenPassword = password
        Task {
            await api.bookmarksJoin(owner.rawValue, jid: room.rawValue, nick: chosenNick, password: chosenPassword)
            await api.chatReopen(owner.rawValue, jid: RoomAddress.chat(room.rawValue))
            await RoomService(api: api, account: owner.rawValue, room: room.rawValue).followAfterJoin(preferredNick: chosenNick)
        }
        dismiss()
        onJoined(owner, room)
    }
}

/// The step `RoomCreator` reports, held by a main-actor object the creator's `@MainActor @Sendable` callback may
/// capture (a view's state may not be).
@MainActor
final class CreationSteps: ObservableObject {
    @Published var step: RoomCreationStep?
}
