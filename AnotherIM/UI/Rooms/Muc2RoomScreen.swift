import SwiftfulRouting
import SwiftUI

/// A room with channels (anotherim-js views/muc2.ts `aim-muc2-room`): its picture, name, words and head count; for
/// one not joined, Join, Ask to join or why it cannot be joined; for a member, the channels under their headings (a
/// text channel opens its chat, joined through its bookmark first; a voice channel shows who is in it and joins its
/// call) and what the permissions allow: a new channel, an invite link, hats, the room's settings, leaving or, for
/// an owner, deleting the room.
struct Muc2RoomScreen: View {
    enum Sheet: Identifiable {
        case newChannel
        case invite
        case settings
        case hats
        case access(TackyTypes.MuxChannel)
        case notify(TackyTypes.MuxChannel)

        var id: String {
            switch self {
            case .newChannel: "new"
            case .invite: "invite"
            case .settings: "settings"
            case .hats: "hats"
            case .access(let channel): "access \(channel.jid)"
            case .notify(let channel): "notify \(channel.jid)"
            }
        }
    }

    enum Question: String, Identifiable {
        case leave
        case destroy

        var id: String { rawValue }
    }

    @Environment(\.router) var router
    @Environment(\.chatPane) var chatPane
    @EnvironmentObject var env: AppEnvironment
    @ObservedObject var store: Muc2Store
    @ObservedObject var voice: Muc2VoiceStore
    let owner: BareJID
    let room: String

    @State private var isJoining = false
    @State var sheet: Sheet?
    @State private var question: Question?
    @State private var watched: Set<String> = []

    init(env: AppEnvironment, owner: BareJID, room: String) {
        _store = ObservedObject(wrappedValue: env.muc2)
        _voice = ObservedObject(wrappedValue: env.muc2Voice)
        self.owner = owner
        self.room = RoomAddress.room(room)
    }

    private var info: TackyTypes.MuxRoom? { store.room(owner, room) }
    private var isMember: Bool { store.isMember(owner, room) }
    var name: String { store.roomName(owner, room) }
    var abilities: Muc2Abilities { store.abilities(owner, room) }

    var body: some View {
        KitForm {
            head
            if isMember {
                channels
                actions
            } else {
                joining
            }
        }
        .listSectionSpacing(.compact)
        .kitPageChrome(String(localized: "Muc2.room.title", defaultValue: "Room"))
        .onAppear {
            watchVoice()
            if store.isUnreadable(owner, room) { retry() }
        }
        .onChange(of: store.revision) { watchVoice() }
        .onDisappear(perform: unwatchVoice)
        .onChange(of: voice.notice) { _, notice in
            guard let notice else { return }
            router.showStatusToast(.warning(title: notice))
            voice.notice = nil
        }
        .sharedSheet(item: $sheet, content: sheetBody)
        .alert(questionTitle, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
            Button(String(localized: .globalCancel), role: .cancel) {}
            switch asked {
            case .leave:
                Button(String(localized: "Muc2.room.leave.confirm", defaultValue: "Leave"), role: .destructive) {
                    Task { say(await store.leave(owner, room: room)) }
                }

            case .destroy:
                Button(String(localized: "Muc2.room.destroy.confirm", defaultValue: "Delete"), role: .destructive) {
                    Task {
                        let why = await store.destroy(owner, room: room)
                        say(why)
                        if why == nil { router.dismissScreen() }
                    }
                }
            }
        } message: { asked in
            switch asked {
            case .leave: Text(String(localized: "Muc2.room.leave.message", defaultValue: "Leave \(name) and all its channels?"))
            case .destroy: Text(String(localized: "Muc2.room.destroy.message", defaultValue: "Delete \(name) and all its channels for everyone?"))
            }
        }
    }

    private var questionTitle: String {
        question == .destroy
            ? String(localized: "Muc2.room.destroy", defaultValue: "Delete room")
            : String(localized: "Muc2.room.leave", defaultValue: "Leave room")
    }

    func say(_ why: String?) {
        guard let why else { return }
        router.showStatusToast(.warning(title: why))
    }

    @ViewBuilder
    private func sheetBody(_ sheet: Sheet) -> some View {
        switch sheet {
        case .newChannel:
            Muc2NewChannelSheet(offersClear: { await store.makesClearChannels(owner, room: room) }, create: { name, kind, category, isClear in
                try await store.createChannel(owner, room: room, name: name, kind: kind, category: category, isClear: isClear)
            })

        case .invite:
            Muc2InviteForm(store: store, owner: owner, room: room)

        case .settings:
            Muc2RoomSettingsSheet(store: store, api: try? env.api(), owner: owner, room: room)

        case .hats:
            RoomHatsSheet(api: try? env.api(), owner: owner, room: room)

        case .access(let channel):
            Muc2ChannelAccessSheet(
                api: try? env.api(), owner: owner, room: room, channel: RoomAddress.room(channel.jid),
                channelName: Muc2ChannelRow.title(channel)
            )

        case .notify(let channel):
            Muc2ChannelNotifySheet(
                api: try? env.api(), owner: owner, room: room, channel: RoomAddress.room(channel.jid),
                roomHasDefaults: abilities.keepsDefaults
            )
        }
    }
}

// MARK: - Sections

private extension Muc2RoomScreen {
    var head: some View {
        Section {
            VStack(spacing: SharedStyle.Space.x4) {
                if let jid = try? BareJID(room) {
                    KitAvatar(avatars: env.avatars, jid: jid, account: owner, size: .large, name: name, isRoom: true)
                        .padding(.bottom, SharedStyle.Space.x4)
                }
                Text(name)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let description = info?.description, !description.isEmpty {
                    Text(description)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .multilineTextAlignment(.center)
                }
                if let line = countLine {
                    Text(line)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }

    var countLine: String? {
        guard let info else { return nil }
        var parts: [String] = []
        if let members = info.members {
            parts.append(String(localized: "Muc2.room.members", defaultValue: "\(members) members"))
        }
        if let online = info.online, online > 0 {
            parts.append(String(localized: "Muc2.room.online", defaultValue: "\(online) online"))
        }
        parts.append(info.public == true
            ? String(localized: "Muc2.room.public", defaultValue: "Public")
            : String(localized: "Muc2.room.unlisted", defaultValue: "Not listed"))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder var joining: some View {
        if info != nil, !store.isKnocked(owner, room), !["invite", "closed"].contains(info?.joinModel ?? "") {
            joinButton
        } else {
            joiningWords
        }
    }

    /// the wide button stands outside a row: a row's shape would clip its corners
    private var joinButton: some View {
        Section {} header: {
            Button(info?.joinModel == "knock"
                ? String(localized: "Muc2.room.askToJoin", defaultValue: "Ask to join")
                : String(localized: "Muc2.room.join", defaultValue: "Join"), action: join)
                .buttonStyle(.kitPrimary)
                .disabled(isJoining)
                .textCase(nil)
                .listRowInsets(EdgeInsets())
        }
    }

    private var joiningWords: some View {
        Section {
            if store.isKnocked(owner, room) {
                Label(String(localized: "Muc2.room.knockSent", defaultValue: "Request sent"), systemImage: "clock")
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if let model = info?.joinModel, model == "invite" || model == "closed" {
                Text(model == "closed"
                    ? String(localized: "Muc2.room.closed", defaultValue: "This room takes no new members")
                    : String(localized: "Muc2.room.inviteOnly", defaultValue: "This room is joined by invitation"))
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if store.isUnreadable(owner, room) {
                Text(String(localized: "Muc2.room.unreadable", defaultValue: "Could not load the room"))
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                action(String(localized: "Rooms.gate.tryAgain", defaultValue: "Try again"), "arrow.clockwise", perform: retry)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder var channels: some View {
        if let list = store.channels(owner, room) {
            ForEach(Muc2Rules.sections(list), id: \.category) { section in
                KitSection(title: section.category.isEmpty ? String(localized: "Muc2.room.channels", defaultValue: "Channels") : section.category) {
                    ForEach(section.channels, id: \.jid) { channel in
                        row(channel)
                    }
                }
            }
        } else {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    func row(_ channel: TackyTypes.MuxChannel) -> some View {
        let jid = RoomAddress.room(channel.jid)
        switch channel.kind {
        case "voice":
            Muc2VoiceChannelRows(
                voice: voice, owner: owner, jid: jid, title: Muc2ChannelRow.title(channel),
                mayModerate: store.can(owner, jid, "mute-members") == true,
                onOpen: { openVoice(jid) },
                onOpenChat: { openChannel(jid) }
            )

        case "feed":
            Muc2ChannelRow(title: Muc2ChannelRow.title(channel), systemImage: "newspaper", isDimmed: true)

        default:
            let entry = store.rowsOf(owner, room).first { $0.bareJID.lowercased() == jid }
            Muc2ChannelRow(
                title: Muc2ChannelRow.title(channel), systemImage: "number",
                unread: UInt64(max(entry?.unread ?? 0, 0)), isMuted: env.isMuted(account: owner, jid: jid),
                isClear: channel.encryption == "none" && jid != RoomAddress.room(room),
                menu: channelMenu(channel), action: { openChannel(jid) }
            )
        }
    }

    func channelMenu(_ channel: TackyTypes.MuxChannel) -> [KitMenuEntry] {
        var entries = [KitMenuEntry.item(KitMenuItem(
            id: "notify", title: String(localized: "Muc2.notify.title", defaultValue: "Notifications"), systemImage: "bell"
        ) { sheet = .notify(channel) })]
        if abilities.can("manage-channels") {
            entries.append(.item(KitMenuItem(
                id: "access", title: String(localized: "Muc2.access.who", defaultValue: "Who can see and write"), systemImage: "lock"
            ) { sheet = .access(channel) }))
        }
        return entries
    }

    @ViewBuilder var actions: some View {
        Section {
            if abilities.can("manage-channels") {
                action(String(localized: "Muc2.room.newChannel", defaultValue: "New channel…"), "plus") { sheet = .newChannel }
            }
            if abilities.can("invite") {
                action(String(localized: "Muc2.room.inviteLink", defaultValue: "Invite link…"), "link") { sheet = .invite }
            }
            if abilities.can("manage-hats") {
                action(String(localized: "Rooms.hats.menu", defaultValue: "Hats…"), "crown") { sheet = .hats }
            }
            if abilities.opensSettings {
                action(String(localized: "Muc2.settings.menu", defaultValue: "Room settings…"), "gearshape") { sheet = .settings }
            }
        }
        Section {
            if abilities.isOwner {
                action(String(localized: "Muc2.room.destroy.menu", defaultValue: "Delete room…"), "xmark.bin", isDestructive: true) { question = .destroy }
            } else {
                action(String(localized: "Muc2.room.leave", defaultValue: "Leave room"), "rectangle.portrait.and.arrow.right", isDestructive: true) { question = .leave }
            }
        }
    }

    func action(_ title: String, _ systemImage: String, isDestructive: Bool = false, perform: @escaping () -> Void) -> some View {
        KitActionRow(title: title, systemImage: systemImage, role: isDestructive ? .destructive : nil, action: perform)
    }
}

// MARK: - Acting

private extension Muc2RoomScreen {
    func retry() {
        Task { await store.refreshRoom(owner, room) }
    }

    func join() {
        isJoining = true
        Task {
            switch await store.join(owner, room: room) {
            case .joined, .knocked:
                break

            case .refused(let why):
                say(why)
            }
            isJoining = false
        }
    }

    /// a text channel's chat, joined through its bookmark first; a voice channel's chat the same way
    func openChannel(_ jid: String) {
        Task {
            await store.openChannel(owner, channel: jid)
            guard let peer = try? BareJID(jid) else { return }
            let entry = store.rowsOf(owner, room).first { $0.bareJID.lowercased() == jid }
            router.showChat(in: chatPane, owner: owner, peer: peer, ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry, isRoom: true))
        }
    }

    /// a voice channel's call, joined first when we are not in it
    func openVoice(_ jid: String) {
        Task {
            if !voice.isInCall(owner, jid) {
                guard await voice.join(owner, jid) else { return }
            }
            let title = store.channel(owner, room: room, jid: jid).map(Muc2ChannelRow.title) ?? name
            router.showScreen(.fullScreenCover) { [env, owner] _ in
                Muc2VoiceCallScreen(env: env, owner: owner, channel: jid, title: title, onOpenChat: { openChannel(jid) })
            }
        }
    }

    /// the page follows its voice channels while it is open
    func watchVoice() {
        guard isMember, let list = store.channels(owner, room) else { return }
        let voiceJIDs = Set(list.filter { $0.kind == "voice" }.map { RoomAddress.room($0.jid) })
        for jid in voiceJIDs.subtracting(watched) { voice.watch(owner, jid) }
        for jid in watched.subtracting(voiceJIDs) { voice.unwatch(owner, jid) }
        watched = voiceJIDs
    }

    func unwatchVoice() {
        for jid in watched { voice.unwatch(owner, jid) }
        watched = []
    }
}

// MARK: - New channel

/// A channel made from its name, text or voice, under an optional heading; a text one without encryption where the
/// service makes such channels.
struct Muc2NewChannelSheet: View {
    @Environment(\.dismiss) private var dismiss
    let offersClear: () async -> Bool
    let create: (String, String, String, Bool) async throws -> String

    @State private var name = ""
    @State private var kind = "text"
    @State private var category = ""
    @State private var mayBeClear = false
    @State private var isEncrypted = true
    @State private var otherwise: Muc2MadeOtherwise?
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        KitFormSheet(
            title: String(localized: "Muc2.channel.new", defaultValue: "New channel"),
            confirmTitle: String(localized: "Muc2.create", defaultValue: "Create"),
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            isWorking: isWorking,
            error: error,
            onCancel: { dismiss() },
            onConfirm: submit,
            content: {
                Section {
                    TextField(String(localized: "Muc2.channel.name", defaultValue: "Name"), text: $name)
                    Picker(String(localized: "Muc2.channel.kind", defaultValue: "Kind"), selection: $kind) {
                        Text(String(localized: "Muc2.channel.kind.text", defaultValue: "Text")).tag("text")
                        Text(String(localized: "Muc2.channel.kind.voice", defaultValue: "Voice")).tag("voice")
                    }
                    .pickerStyle(.segmented)
                    TextField(String(localized: "Muc2.channel.category", defaultValue: "Category (optional)"), text: $category)
                }
                if mayBeClear, kind == "text" {
                    KitSection(note: isEncrypted
                        ? nil
                        : String(localized: "Muc2.create.encryption.off", defaultValue: "The server and everyone let in can read it. Can’t be changed later")) {
                        KitToggleRow(title: String(localized: "Muc2.create.encryption", defaultValue: "Encryption"), isOn: $isEncrypted)
                    }
                }
            }
        )
        .alert(otherwise?.localizedDescription ?? "", isPresented: Binding(get: { otherwise != nil }, set: { if !$0 { otherwise = nil } })) {
            Button(String(localized: "Kit.close", defaultValue: "Close"), role: .cancel) { dismiss() }
        }
        .task { mayBeClear = await offersClear() }
        .onChange(of: kind) { if kind == "voice" { isEncrypted = true } }
    }

    private func submit() {
        isWorking = true
        Task {
            do {
                _ = try await create(
                    name.trimmingCharacters(in: .whitespacesAndNewlines), kind,
                    category.trimmingCharacters(in: .whitespacesAndNewlines), !isEncrypted
                )
                dismiss()
            } catch let made as Muc2MadeOtherwise {
                otherwise = made
            } catch {
                self.error = ErrorText.message(error)
            }
            isWorking = false
        }
    }
}
