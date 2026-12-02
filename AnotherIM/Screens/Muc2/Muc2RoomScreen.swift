import SwiftfulRouting
import SwiftUI
import UIKit

/// A MUC2 room's page (anotherim-js views/muc2.ts `aim-muc2-room`): its
/// name, description and head count; Join, Ask to join, or why it cannot be
/// joined; then, for a member, its channels under their headings -- a text
/// channel opens its chat (joined through its bookmark first), a voice
/// channel shows who is in it and joins its call -- and what our
/// permissions allow: a new channel, an invite link, leaving or, for an
/// owner, deleting the room. Conversations-like and short.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10). Room settings,
/// hats and a channel's presets (HANDBOOK §muc2 update_room, hats,
/// set_overwrites) have no screen here yet.
struct Muc2RoomScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var store: Muc2Store
    @ObservedObject private var voice: Muc2VoiceStore
    let owner: BareJID
    /// The room's JID, lower case.
    let room: String

    @State private var busy = false
    @State private var showsNewChannel = false
    @State private var showsLeave = false
    @State private var showsDestroy = false
    @State private var showsInvite = false
    @State private var showsHats = false
    /// The channel whose access is chosen (Muc2ChannelAccess.swift).
    @State private var accessChannel: TackyTypes.MuxChannel?
    @State private var showsSettings = false
    @State private var watched: Set<String> = []

    init(env: AppEnvironment, owner: BareJID, room: String) {
        _store = ObservedObject(wrappedValue: env.muc2)
        _voice = ObservedObject(wrappedValue: env.muc2Voice)
        self.owner = owner
        self.room = RoomAddress.room(room)
    }

    private var info: TackyTypes.MuxRoom? { store.room(owner, room) }
    private var isMember: Bool { store.isMember(owner, room) }
    private var name: String { store.roomName(owner, room) }

    private func can(_ permission: String) -> Bool {
        store.can(owner, room, permission) == true
    }

    var body: some View {
        Form {
            headerSection
            if isMember {
                channelsSections
                actionsSection
            } else {
                joinSection
            }
        }
        .listSectionSpacing(.compact)
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: "Muc2.room.title", defaultValue: "Room"))
        .onAppear(perform: watchVoice)
        .onChange(of: store.revision) { _, _ in watchVoice() }
        .onDisappear(perform: unwatchVoice)
        .onChange(of: voice.notice) { _, notice in
            guard let notice else { return }
            router.showStatusToast(.warning(title: notice))
            voice.notice = nil
        }
        .sheet(isPresented: $showsNewChannel) {
            Muc2NewChannelSheet { name, kind, category in
                try await store.createChannel(owner, room: room, name: name, kind: kind, category: category)
            }
        }
        .sheet(isPresented: $showsInvite) {
            Muc2InviteForm(store: store, owner: owner, room: room)
        }
        .sheet(item: Binding(get: { accessChannel.map { AccessTarget(channel: $0) } }, set: { if $0 == nil { accessChannel = nil } })) { target in
            Muc2ChannelAccessSheet(
                api: try? env.api(), owner: owner, room: RoomAddress.room(room), channel: RoomAddress.room(target.channel.jid),
                channelName: target.channel.name ?? target.channel.jid
            )
        }
        .alert(String(localized: "Muc2.room.leave", defaultValue: "Leave room"), isPresented: $showsLeave) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Muc2.room.leave.confirm", defaultValue: "Leave"), role: .destructive) {
                Task { await say(store.leave(owner, room: room)) }
            }
        } message: {
            Text(String(localized: "Muc2.room.leave.message", defaultValue: "Leave \(name) and all its channels?"))
        }
        .sheet(isPresented: $showsHats) {
            RoomHatsSheet(api: try? env.api(), owner: owner, room: room)
        }
        .sheet(isPresented: $showsSettings) {
            Muc2RoomSettingsSheet(store: store, api: try? env.api(), owner: owner, room: room)
        }
        .alert(String(localized: "Muc2.room.destroy", defaultValue: "Delete room"), isPresented: $showsDestroy) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Muc2.room.destroy.confirm", defaultValue: "Delete"), role: .destructive) {
                Task {
                    let why = await store.destroy(owner, room: room)
                    await say(why)
                    if why == nil { router.dismissScreen() }
                }
            }
        } message: {
            Text(String(localized: "Muc2.room.destroy.message", defaultValue: "Delete \(name) and all its channels for everyone?"))
        }
    }

    private func say(_ why: String?) async {
        guard let why else { return }
        router.showStatusToast(.warning(title: why))
    }
}

// MARK: - Sections

private extension Muc2RoomScreen {
    var headerSection: some View {
        SharedSection {
            VStack(spacing: SharedStyle.Space.x4) {
                if let jid = try? BareJID(room) {
                    PeerAvatarView(avatars: env.avatars, jid: jid, account: owner, iconSize: .large, letterSource: name, isRoom: true)
                        .padding(.bottom, SharedStyle.Space.x4)
                }
                Text(name)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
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

    @ViewBuilder var joinSection: some View {
        SharedSection {
            if store.isKnocked(owner, room) {
                Label(String(localized: "Muc2.room.knockSent", defaultValue: "Request sent"), systemImage: "clock")
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if let model = info?.joinModel, model == "invite" || model == "closed" {
                Text(model == "closed"
                    ? String(localized: "Muc2.room.closed", defaultValue: "This room takes no new members")
                    : String(localized: "Muc2.room.inviteOnly", defaultValue: "This room is joined by invitation"))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if let info {
                Button(info.joinModel == "knock"
                    ? String(localized: "Muc2.room.askToJoin", defaultValue: "Ask to join")
                    : String(localized: "Muc2.room.join", defaultValue: "Join")) {
                    join()
                }
                .disabled(busy)
            } else {
                ProgressView()
            }
        }
    }

    /// One section per heading, each channel a row; a voice channel's
    /// occupants under it.
    @ViewBuilder var channelsSections: some View {
        if let channels = store.channels(owner, room) {
            ForEach(Muc2Rules.sections(channels), id: \.category) { section in
                SharedSection(section.category.isEmpty
                    ? String(localized: "Muc2.room.channels", defaultValue: "Channels")
                    : section.category) {
                    ForEach(section.channels, id: \.jid) { channel in
                        channelRow(channel)
                    }
                }
            }
        } else {
            SharedSection { ProgressView() }
        }
    }

    @ViewBuilder func channelRow(_ channel: TackyTypes.MuxChannel) -> some View {
        let jid = RoomAddress.room(channel.jid)
        let title = (channel.name ?? "").isEmpty ? String(jid.split(separator: "@").first ?? "") : channel.name ?? ""
        switch channel.kind {
        case "voice":
            Muc2VoiceChannelRow(
                voice: voice, owner: owner, jid: jid, title: title,
                mayModerate: store.can(owner, jid, "mute-members") == true,
                onOpen: { openVoice(jid) },
                onOpenChat: { openChannel(jid) }
            )

        case "feed":
            // TODO: a feed channel (HANDBOOK §muc2, Muc2Channel.node) has no page yet.
            Label(title, systemImage: "newspaper")
                .foregroundStyle(SharedStyle.Colors.Text.sub)

        default:
            Button { openChannel(jid) } label: {
                HStack {
                    Image(systemName: "number")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    Text(title)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Spacer()
                    if let row = store.rowsOf(owner, room).first(where: { $0.bareJID.lowercased() == jid }), row.unread > 0 {
                        Text("\(row.unread)")
                            .font(SharedStyle.Fonts.badge)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
            .contextMenu {
                if can("manage-channels") {
                    Button(String(localized: "Muc2.access.who", defaultValue: "Who can see and write"), systemImage: "lock") {
                        accessChannel = channel
                    }
                }
            }
            .swipeActions(edge: .trailing) {
                if can("manage-channels") {
                    Button(String(localized: "Muc2.access.short", defaultValue: "Access"), systemImage: "lock") {
                        accessChannel = channel
                    }
                    .tint(SharedStyle.Colors.Elements.active)
                }
            }
        }
    }

    @ViewBuilder var actionsSection: some View {
        SharedSection {
            if can("manage-channels") {
                Button(String(localized: "Muc2.room.newChannel", defaultValue: "New channel…"), systemImage: "plus") {
                    showsNewChannel = true
                }
            }
            if can("invite") {
                Button(String(localized: "Muc2.room.inviteLink", defaultValue: "Invite link…"), systemImage: "link") {
                    showsInvite = true
                }
            }
            if can("manage-hats") {
                Button(String(localized: "Rooms.hats.menu", defaultValue: "Hats…"), systemImage: "crown") { showsHats = true }
            }
            if can("manage-room") || (can("manage-channels") && (info?.features ?? []).contains(Muc2DefaultRules.feature)) {
                Button(String(localized: "Muc2.settings.menu", defaultValue: "Room settings…"), systemImage: "gearshape") { showsSettings = true }
            }
            if store.isOwner(owner, room) {
                Button(String(localized: "Muc2.room.destroy.menu", defaultValue: "Delete room…"), systemImage: "xmark.bin", role: .destructive) {
                    showsDestroy = true
                }
            } else {
                Button(String(localized: "Muc2.room.leave", defaultValue: "Leave room"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    showsLeave = true
                }
            }
        }
    }
}

// MARK: - Acting

private extension Muc2RoomScreen {
    func join() {
        busy = true
        Task {
            switch await store.join(owner, room: room) {
            case .joined, .knocked:
                break

            case .refused(let why):
                router.showStatusToast(.warning(title: why))
            }
            busy = false
        }
    }

    /// A text channel's chat, joined through its bookmark first when it is
    /// not; a voice channel's chat the same way (its JID is a room too).
    func openChannel(_ jid: String) {
        Task {
            await store.openChannel(owner, channel: jid)
            guard let peer = try? BareJID(jid) else { return }
            let entry = store.rowsOf(owner, room).first { $0.bareJID.lowercased() == jid }
            router.showChat(in: chatPane, owner: owner, peer: peer, ChatViewModel(
                appEnv: env, owner: owner, peer: peer, entry: entry, isRoom: true
            ))
        }
    }

    /// A voice channel: its call's screen, joined first when we are not in it.
    func openVoice(_ jid: String) {
        Task {
            if !voice.isInCall(owner, jid) {
                guard await voice.join(owner, jid) else { return }
            }
            let title = store.channel(owner, room: room, jid: jid)?.name ?? name
            router.showScreen(.fullScreenCover) { [env, owner] _ in
                Muc2VoiceCallScreen(env: env, owner: owner, channel: jid, title: title)
            }
        }
    }

    /// The voice channels on the page are followed while it is open.
    func watchVoice() {
        guard isMember, let channels = store.channels(owner, room) else { return }
        let voiceJIDs = Set(channels.filter { $0.kind == "voice" }.map { RoomAddress.room($0.jid) })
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

/// A channel made from its name (its address follows from it), of kind text
/// or voice, under an optional heading.
struct Muc2NewChannelSheet: View {
    @Environment(\.dismiss) private var dismiss
    let create: (String, String, String) async throws -> String

    @State private var name = ""
    @State private var kind = "text"
    @State private var category = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                SharedSection {
                    TextField(String(localized: "Muc2.channel.name", defaultValue: "Name"), text: $name)
                    Picker(String(localized: "Muc2.channel.kind", defaultValue: "Kind"), selection: $kind) {
                        Text(String(localized: "Muc2.channel.kind.text", defaultValue: "Text")).tag("text")
                        Text(String(localized: "Muc2.channel.kind.voice", defaultValue: "Voice")).tag("voice")
                    }
                    .pickerStyle(.segmented)
                    TextField(String(localized: "Muc2.channel.category", defaultValue: "Category (optional)"), text: $category)
                }
                if let error {
                    Text(error)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
            .navigationTitle(String(localized: "Muc2.channel.new", defaultValue: "New channel"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Muc2.create", defaultValue: "Create")) { submit() }
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func submit() {
        busy = true
        Task {
            do {
                _ = try await create(name.trimmingCharacters(in: .whitespacesAndNewlines), kind, category.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            } catch {
                self.error = XMPPError.from(error).message
            }
            busy = false
        }
    }
}

// MARK: - Invite link

/// An invite link just made, for the sheet: the landing page when the room
/// gives one, else the xmpp: link.
struct Muc2InviteLink: Identifiable {
    let link: String
    let uri: String
    let expire: Int64

    var id: String { link }

    init(_ invite: TackyTypes.MuxInvite) {
        uri = invite.uri ?? ""
        link = uri
        expire = invite.expire ?? 0
    }
}

/// A link just made: the link, until when, Share… and Copy link.
struct Muc2InviteLinkView: View {
    let link: Muc2InviteLink

    var body: some View {
        Form {
            SharedSection(String(localized: "Muc2.invite.link", defaultValue: "Link")) {
                Text(link.link)
                    .textSelection(.enabled)
                    .font(SharedStyle.Fonts.callout.monospaced())
                if link.expire > 0 {
                    Text(String(localized: "Muc2.invite.expires", defaultValue: "Expires \(dateFromMicroseconds(link.expire).formatted(date: .abbreviated, time: .shortened))"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            SharedSection {
                if let url = URL(string: link.link) {
                    ShareLink(item: url) {
                        Label(String(localized: "Muc2.invite.share", defaultValue: "Share…"), systemImage: "square.and.arrow.up")
                    }
                }
                Button(String(localized: "Muc2.invite.copy", defaultValue: "Copy link"), systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = link.link
                }
            }
        }
    }
}

/// A channel for the access sheet, by its address.
private struct AccessTarget: Identifiable {
    let channel: TackyTypes.MuxChannel
    var id: String { channel.jid }
}
