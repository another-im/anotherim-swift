import SwiftUI

/// Join a group by its address or a link: the account when there are several, the address with what the group
/// says of itself, the nickname, the password (always there, a group saying nothing of it until it refuses),
/// and a service's directory. Join waits for the group's answer; a refusal stays in the sheet in its words.
struct JoinRoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment

    var initialAddress = ""
    /// a link's: its password, and the account it acts from
    var initialPassword: String?
    var initialOwner: BareJID?
    /// the link's room is none of the account's: the sheet says who will see our address, and nothing is asked of
    /// the room before Join
    var isUnknownLink = false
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
    @State private var isJoining = false
    @State private var refusal: String?

    var body: some View {
        KitFormSheet(
            title: String(localized: "Rooms.join.title", defaultValue: "Join a group"),
            confirmTitle: String(localized: "Rooms.gate.join", defaultValue: "Join"),
            canConfirm: parsed != nil && owner != nil && !nick.trimmingCharacters(in: .whitespaces).isEmpty,
            isWorking: isJoining,
            error: refusal,
            onCancel: { dismiss() },
            onConfirm: join,
            content: {
                if accounts.count > 1 {
                    Section { accountPicker }
                }
                addressSection
                if let preview {
                    Section { RoomJoinPreview(info: preview) }
                }
                Section {
                    TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $nick)
                    // one field, so a preview coming in while it is typed in only changes its prompt
                    SecureField(
                        preview?.passwordProtected == true || parsed?.password != nil
                            ? String(localized: "Rooms.join.password", defaultValue: "Password")
                            : String(localized: "Rooms.new.password", defaultValue: "Password (optional)"),
                        text: $password
                    )
                }
                directorySection
            }
        )
        .disabled(isJoining)
        .task { await load() }
        .onChange(of: address) { _, _ in schedulePreview() }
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

    private var addressSection: some View {
        KitSection(note: warning) {
            if asksNothing {
                Text(verbatim: initialAddress)
                    .kitNoHyphens()
                    .textSelection(.enabled)
            } else {
                TextField(String(localized: "Rooms.join.address", defaultValue: "room@conference.example.org or xmpp: link"), text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
            }
            if !address.isEmpty, parsed == nil {
                Text(String(localized: "Rooms.join.invalid", defaultValue: "That is not a group address"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
    }

    private var directorySection: some View {
        KitSection(title: String(localized: "Rooms.directory", defaultValue: "Directory"), note: directoryNote) {
            HStack(spacing: SharedStyle.Space.x8) {
                TextField(String(localized: "Rooms.new.service", defaultValue: "Service"), text: $service)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if isBrowsing {
                    ProgressView()
                } else {
                    Button(String(localized: "Rooms.directory.browse", defaultValue: "Browse"), action: browse)
                        .buttonStyle(.borderless)
                        .disabled(service.isEmpty)
                }
            }
            ForEach(directory ?? []) { room in
                Button {
                    address = room.jid
                } label: {
                    KitRow(
                        title: room.name.isEmpty ? room.jid : room.name,
                        subtitle: room.name.isEmpty ? nil : room.jid,
                        leading: { EmptyView() },
                        trailing: {
                            if let count = room.occupants {
                                Text(verbatim: "\(count)")
                                    .font(SharedStyle.Fonts.body)
                                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                            }
                        }
                    )
                }
                .buttonStyle(KitRowButtonStyle())
            }
        }
    }

    private var asksNothing: Bool {
        // empty until `load`
        isUnknownLink && (address.isEmpty || parsed?.room == RoomAddress.room(initialAddress))
    }

    private var warning: String? {
        guard asksNothing else { return nil }
        return String(
            localized: "Links.ask.join.message",
            defaultValue: "Joining shows your address to the room and everyone in it. Join only if you know who runs it"
        )
    }

    private var parsed: RoomAddress.Parsed? {
        RoomAddress.parse(address)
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
        refusal = nil
        guard let room = parsed?.room, let owner, let api = try? env.api() else { return }
        if let password = parsed?.password { self.password = password }
        guard !asksNothing else { return }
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
                let reason = XMPPError.from(error).message
                directory = nil
                directoryNote = String(localized: "Rooms.directory.failed", defaultValue: "Could not list the groups: \(reason)")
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
        refusal = nil
        let muc2 = env.muc2
        Task {
            defer { isJoining = false }
            // a room with channels' link (libtacky 1.3): its password is an invite token, redeemed by the room's
            // native join, which joins the lobby
            if await muc2.isKnownRoom(owner, room: room.rawValue) {
                let wasIn = muc2.isMember(owner, room.rawValue)
                // a used-up link still opens a room we are in
                if case .refused(let why) = await muc2.join(owner, room: room.rawValue, token: chosenPassword, nick: chosenNick), !wasIn {
                    refusal = why
                    return
                }
                dismiss()
                onJoined(owner, room)
                return
            }
            do {
                // joined with what the link gave, then bookmarked without it unless it is the room's own password
                try await api.mucJoinByLink(owner.rawValue, uri: RoomAddress.joinURI(room.rawValue, password: chosenPassword), nick: chosenNick)
            } catch {
                refusal = XMPPError.from(error).message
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

/// What a group says of itself before the join: its name, its description, and how many are in with what it asks.
struct RoomJoinPreview: View {
    let info: TackyTypes.MucRoomInfo

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            Text(info.name?.isEmpty == false ? info.name ?? "" : info.jid)
                .font(SharedStyle.Fonts.headline)
                .foregroundStyle(SharedStyle.Colors.Text.main)
            if let description = info.description, !description.isEmpty {
                Text(description)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            if !flags.isEmpty {
                Text(flags)
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var flags: String {
        var parts: [String] = []
        if let count = info.occupants { parts.append(String(localized: "Rooms.join.people", defaultValue: "\(count) people")) }
        if info.passwordProtected { parts.append(String(localized: "Rooms.join.flag.password", defaultValue: "password")) }
        if info.membersOnly { parts.append(String(localized: "Rooms.join.flag.membersOnly", defaultValue: "members only")) }
        if info.archived { parts.append(String(localized: "Rooms.join.flag.archived", defaultValue: "history kept")) }
        return parts.joined(separator: " · ")
    }
}
