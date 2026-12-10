import PhotosUI
import SwiftUI
import UIKit

/// The account's contacts, ticked to invite (GROUPCHATS-SPEC.md §5.2, §3.3).
struct ContactPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let owner: BareJID
    let title: String
    var excluded: Set<String> = []
    var note: String?
    let onDone: ([String]) -> Void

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
                        .disabled(selected.isEmpty)
                    }
                }
        }
    }

    @State private var selected: Set<String> = []
}

/// The roster with a search and ticks; chips of the chosen ones on top.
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
                SharedSection {
                    Text(note)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            if !selected.isEmpty {
                SharedSection {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Array(selected).sorted(), id: \.self) { jid in
                                Button {
                                    selected.remove(jid)
                                } label: {
                                    HStack(spacing: SharedStyle.Space.x4) {
                                        Text(name(of: jid))
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                    .font(SharedStyle.Fonts.subheadline)
                                    .padding(.horizontal, SharedStyle.Space.x8)
                                    .padding(.vertical, SharedStyle.Space.x4)
                                    .background(SharedStyle.Colors.Elements.active.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            if isLoading {
                ProgressView()
            } else if filtered.isEmpty {
                Text(String(localized: "Rooms.contacts.none", defaultValue: "No contacts to pick"))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            ForEach(filtered) { contact in
                Button {
                    if selected.contains(contact.jid) {
                        selected.remove(contact.jid)
                    } else {
                        selected.insert(contact.jid)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(name(of: contact.jid))
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                            Text(contact.jid)
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                        Spacer()
                        Image(systemName: selected.contains(contact.jid) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected.contains(contact.jid) ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
                    }
                }
                .accessibilityAddTraits(selected.contains(contact.jid) ? .isSelected : [])
            }
        }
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

/// "New group" (§5.2): people first, then the name, the kind, the details;
/// the creation runs `RoomCreator` with its steps on screen.
struct NewGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment

    /// Called with the account and the new room's JID once it exists.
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
            .toolbar {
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
                            .disabled(owner == nil)
                    } else {
                        Button(String(localized: "Rooms.new.create", defaultValue: "Create")) { create() }
                            .disabled(!canCreate)
                    }
                }
            }
            .overlay {
                if let progress {
                    VStack(spacing: SharedStyle.Space.x12) {
                        ProgressView()
                        Text(text(of: progress))
                            .font(SharedStyle.Fonts.subheadline)
                    }
                    .padding(SharedStyle.Space.x16)
                    .materialBackground(cornerRadius: SharedStyle.CornerRadius.default)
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
        .interactiveDismissDisabled(progress != nil)
        .onChange(of: steps.step) { _, step in
            if progress != nil, let step { progress = step }
        }
        .task { await loadAccounts() }
        .onChange(of: avatarItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    avatar = RoomAvatarEncoding.png(from: data)
                }
            }
        }
    }

    private var detailsForm: some View {
        Form {
            if accounts.count > 1 {
                Picker(String(localized: "Rooms.account", defaultValue: "Account"), selection: Binding(get: { owner ?? accounts[0] }, set: { owner = $0 })) {
                    ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            SharedSection {
                // Made here: the picker's label is drawn off the main actor,
                // where the sheet's state cannot be read.
                let preview = avatar.flatMap { AvatarService.sourceImage($0) }.map { Image(uiImage: $0) }
                HStack(spacing: SharedStyle.Space.x12) {
                    PhotosPicker(selection: $avatarItem, matching: .images) {
                        Group {
                            if let preview {
                                preview.resizable().scaledToFill()
                            } else {
                                Image(systemName: "camera.circle.fill").resizable()
                                    .foregroundStyle(SharedStyle.Colors.Elements.inactive)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(Circle())
                    }
                    .accessibilityLabel(String(localized: "Rooms.avatar.change", defaultValue: "Change the group's picture"))
                    TextField(String(localized: "Rooms.new.name", defaultValue: "Group name"), text: $name)
                }
                TextField(String(localized: "Rooms.new.description", defaultValue: "Description (optional)"), text: $details, axis: .vertical)
            }
            SharedSection {
                Picker(String(localized: "Rooms.new.kind", defaultValue: "Kind"), selection: $preset) {
                    Text(String(localized: "Rooms.new.private", defaultValue: "Private group")).tag(RoomPreset.privateGroup)
                    Text(String(localized: "Rooms.new.channel", defaultValue: "Public channel")).tag(RoomPreset.publicChannel)
                }
                .pickerStyle(.segmented)
                if preset == .publicChannel {
                    TextField(String(localized: "Rooms.new.address", defaultValue: "Address, e.g. news"), text: $localpart)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } footer: {
                Text(preset == .privateGroup
                    ? String(localized: "Rooms.new.private.footer", defaultValue: "Invite only. End-to-end encrypted; members see each other’s addresses")
                    : String(localized: "Rooms.new.channel.footer", defaultValue: "Anyone can find and join. No end-to-end encryption; only moderators see addresses"))
            }
            SharedSection(String(localized: "Rooms.new.advanced", defaultValue: "Advanced")) {
                TextField(String(localized: "Rooms.new.service", defaultValue: "Service (found automatically)"), text: $service)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $nick)
                SecureField(String(localized: "Rooms.new.password", defaultValue: "Password (optional)"), text: $password)
            }
            if !invitees.isEmpty {
                SharedSection {
                    Text(String(localized: "Rooms.new.inviting", defaultValue: "\(invitees.count) people will be invited"))
                }
            }
        }
        .disabled(progress != nil)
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
        // The creator waits for its room's `muc Created` alone.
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
        case .findingService: return String(localized: "Rooms.new.step.service", defaultValue: "Finding the group service…")
        case .creating: return String(localized: "Rooms.new.step.creating", defaultValue: "Creating the group…")
        case .configuring: return String(localized: "Rooms.new.step.configuring", defaultValue: "Setting it up…")
        case .saving: return String(localized: "Rooms.new.step.saving", defaultValue: "Saving it to your devices…")
        case .inviting(let done, let total): return String(localized: "Rooms.new.step.inviting", defaultValue: "Inviting (\(done) of \(total))…")
        }
    }
}

/// "Join a group" (§5.3): an address or `xmpp:` link, a preview of what the
/// room says it is, the nick and password, and the service's directory.
struct JoinRoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment

    var initialAddress = ""
    /// A link's: its password, and the account it acts from (`XMPPLinkPresenter`).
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
    /// a join by a password or an invite link waits for the room's answer: its refusal is said here
    @State private var isJoining = false
    @State private var joinError: String?

    var body: some View {
        NavigationStack {
            Form {
                if accounts.count > 1 {
                    Picker(String(localized: "Rooms.account", defaultValue: "Account"), selection: Binding(get: { owner ?? accounts[0] }, set: { owner = $0 })) {
                        ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                SharedSection {
                    TextField(String(localized: "Rooms.join.address", defaultValue: "room@conference.example.org or xmpp: link"), text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                    if !address.isEmpty, parsed == nil {
                        Text(String(localized: "Rooms.join.invalid", defaultValue: "That is not a group address"))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }
                if let preview {
                    SharedSection {
                        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                            Text(preview.name?.isEmpty == false ? preview.name ?? "" : preview.jid)
                                .font(SharedStyle.Fonts.headline)
                            if let description = preview.description, !description.isEmpty {
                                Text(description).font(SharedStyle.Fonts.subheadline)
                            }
                            Text(flags(of: preview))
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                }
                SharedSection {
                    TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $nick)
                    // always there: a room we are not in says nothing of its password until the join is refused.
                    // one field, so a preview coming in while it is typed in only changes its prompt
                    SecureField(
                        preview?.passwordProtected == true || parsed?.password != nil
                            ? String(localized: "Rooms.join.password", defaultValue: "Password")
                            : String(localized: "Rooms.new.password", defaultValue: "Password (optional)"),
                        text: $password
                    )
                    if let joinError {
                        Text(joinError)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }
                SharedSection(String(localized: "Rooms.directory", defaultValue: "Directory")) {
                    HStack {
                        TextField(String(localized: "Rooms.new.service", defaultValue: "Service"), text: $service)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(String(localized: "Rooms.directory.browse", defaultValue: "Browse")) { browse() }
                            .disabled(service.isEmpty || isBrowsing)
                    }
                    if isBrowsing {
                        ProgressView()
                    }
                    if let directoryNote {
                        Text(directoryNote)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    ForEach(directory ?? []) { room in
                        Button {
                            address = room.jid
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(room.name.isEmpty ? room.jid : room.name)
                                        .foregroundStyle(SharedStyle.Colors.Text.main)
                                    Text(room.jid)
                                        .font(SharedStyle.Fonts.caption)
                                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                                }
                                Spacer()
                                if let count = room.occupants {
                                    Text("\(count)")
                                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Rooms.join.title", defaultValue: "Join a group"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Rooms.gate.join", defaultValue: "Join")) { join() }
                        .disabled(parsed == nil || owner == nil || isJoining || nick.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .task { await load() }
        .onChange(of: address) { _, _ in schedulePreview() }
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

    /// The room's own description, asked 400 ms after the typing stops.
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
        let follow = {
            await api.chatReopen(owner.rawValue, jid: RoomAddress.chat(room.rawValue))
            await RoomService(api: api, account: owner.rawValue, room: room.rawValue).followAfterJoin(preferredNick: chosenNick)
        }
        guard !chosenPassword.isEmpty else {
            Task {
                await api.bookmarksJoin(owner.rawValue, jid: room.rawValue, nick: chosenNick, password: "")
                await follow()
            }
            dismiss()
            onJoined(owner, room)
            return
        }
        isJoining = true
        joinError = nil
        let muc2 = env.muc2
        Task {
            defer { isJoining = false }
            // A room with channels' link (libtacky 1.3): its password is an invite
            // token, redeemed by the room's native join, which joins the lobby.
            if await muc2.isKnownRoom(owner, room: room.rawValue) {
                _ = await muc2.join(owner, room: room.rawValue, token: chosenPassword, nick: chosenNick)
                dismiss()
                onJoined(owner, room)
                return
            }
            do {
                // The room is joined with what the link gave, then bookmarked
                // without it unless it is the room's own password.
                try await api.mucJoinByLink(owner.rawValue, uri: RoomAddress.joinURI(room.rawValue, password: chosenPassword), nick: chosenNick)
            } catch {
                joinError = XMPPError.from(error).message
                return
            }
            let info = try? await api.mucRoomInfo(owner.rawValue, jid: room.rawValue)
            let kept = RoomAddress.bookmarkPassword(chosenPassword, info: info)
            await api.bookmarksJoin(owner.rawValue, jid: room.rawValue, nick: chosenNick, password: kept)
            await follow()
            dismiss()
            onJoined(owner, room)
        }
    }
}

/// The step `RoomCreator` reports, held by a main-actor object the creator's
/// `@MainActor @Sendable` callback may capture (a view's state may not be).
@MainActor
final class CreationSteps: ObservableObject {
    @Published var step: RoomCreationStep?
}
