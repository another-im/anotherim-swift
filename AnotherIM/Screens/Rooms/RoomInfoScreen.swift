import PhotosUI
import SwiftfulRouting
import SwiftUI
import UIKit

/// The group's page (GROUPCHATS-SPEC.md §5.5), laid out as the contact page
/// is and after anotherim-js muc-details.ts: the picture, the name and the
/// head count; the tiles -- Members, Call, Invite, Encryption and More; the
/// facts (the topic, the description, the address with copy and QR, Join
/// automatically); where you stand in it; the first members; encryption
/// and notifications; the owner's and admins' pages; leave, delete; and the
/// chat's media, files and links under their tabs to the card's end.
struct RoomInfoScreen: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isWideWindow) private var isWideWindow
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    /// The nicks' colours, for the rows drawn from values.
    @ObservedObject private var authors: RoomAuthorsModel
    /// "@nick" into the chat's field, handed on to the members page.
    var onMention: ((String) -> Void)?

    @State private var subjectDraft = ""
    @State private var nickDraft = ""
    @State private var editingSubject = false
    @State private var editingNick = false
    @State private var showsInvite = false
    @State private var showsQRCode = false
    @State private var showsHats = false
    @State private var showsDestroy = false
    @State private var destroyConfirmation = ""
    @State private var showsRemove = false
    @State private var showsLeave = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var inviteFailures: [String: String] = [:]
    /// the chat's media at the card's foot, made once the page has its environment
    @State private var media: ContactAttachmentsViewModel?

    init(room: RoomViewModel, onMention: ((String) -> Void)? = nil) {
        self.room = room
        _authors = ObservedObject(wrappedValue: room.authors)
        self.onMention = onMention
    }

    var body: some View {
        Form {
            headerSection
            factsSection
            youSection
            membersSection
            chatSection
            notificationsSection
            if room.abilities.canConfigure || room.abilities.canSeeBanList {
                managementSection
            }
            dangerSection
            if let media {
                ContactAttachmentsPane(model: media)
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, SharedStyle.Space.x8, for: .scrollContent)
        .background(SharedStyle.Colors.Background.light)
        .contactAttachments(media)
        .sharedPageBar(
            title: String(localized: "Rooms.info.title", defaultValue: "Group info"),
            peer: SharedPagePeer(
                name: room.title,
                line: .room(subtitle: room.subtitle, typists: []),
                avatar: AnyView(PeerAvatarView(avatars: env.avatars, jid: room.room, account: room.owner, iconSize: .small, letterSource: room.title))
            )
        )
        .task {
            await room.start()
        }
        .task {
            guard media == nil else { return }
            let model = ContactAttachmentsViewModel(appEnv: env, owner: room.owner, peerJID: room.room, chatJID: room.chatJID)
            media = model
            await model.prepare()
        }
        .onDisappear {
            room.stop()
        }
        .onChange(of: room.didForget) { _, forgot in
            guard forgot else { return }
            if let modal { modal.close(from: router) } else { router.dismissScreenStack() }
        }
        .onChange(of: avatarItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let png = RoomAvatarEncoding.png(from: data) {
                    await room.setRoomAvatar(png)
                }
                avatarItem = nil
            }
        }
        .alert(String(localized: "Rooms.subject.title", defaultValue: "Topic"), isPresented: $editingSubject) {
            TextField(String(localized: "Rooms.subject.placeholder", defaultValue: "What the group is about now"), text: $subjectDraft)
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.save", defaultValue: "Save")) {
                Task { await room.setSubject(subjectDraft) }
            }
        }
        .alert(String(localized: "Rooms.nick.title", defaultValue: "Your nickname in this group"), isPresented: $editingNick) {
            TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $nickDraft)
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.save", defaultValue: "Save")) {
                Task { await room.setNick(nickDraft) }
            }
        }
        .alert(String(localized: "Rooms.destroy", defaultValue: "Delete group"), isPresented: $showsDestroy) {
            TextField(room.title, text: $destroyConfirmation)
            Button(.globalCancel, role: .cancel) { destroyConfirmation = "" }
            Button(String(localized: "Rooms.destroy", defaultValue: "Delete group"), role: .destructive) {
                let confirmed = destroyConfirmation.trimmingCharacters(in: .whitespacesAndNewlines) == room.title
                destroyConfirmation = ""
                guard confirmed else {
                    room.lastError = String(localized: "Rooms.destroy.mismatch", defaultValue: "The name did not match; nothing was deleted")
                    return
                }
                Task { await room.destroy(reason: nil) }
            }
        } message: {
            Text(String(localized: "Rooms.destroy.message", defaultValue: "The group is deleted for everyone, for good. Type its name to confirm"))
        }
        .alert(String(localized: "Rooms.leave", defaultValue: "Leave group"), isPresented: $showsLeave) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), role: .destructive) {
                Task { await room.leave() }
            }
        } message: {
            Text(RoomOwnership.isLastOwner(room.owner.rawValue, members: room.state.members)
                ? String(localized: "Rooms.leave.lastOwner", defaultValue: "You’re the only owner. Name another first, or nobody can manage the group")
                : String(localized: "Rooms.leave.message", defaultValue: "Its history stays on this device"))
        }
        .alert(String(localized: "Rooms.remove", defaultValue: "Leave and delete"), isPresented: $showsRemove) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.remove.keepHistory", defaultValue: "Leave, keep history")) {
                Task { await room.remove(clearHistory: false) }
            }
            Button(String(localized: "Rooms.remove.clearHistory", defaultValue: "Leave and clear history"), role: .destructive) {
                Task { await room.remove(clearHistory: true) }
            }
        } message: {
            Text(String(localized: "Rooms.remove.message", defaultValue: "The group is removed from all your devices"))
        }
        .sheet(isPresented: $showsHats) {
            RoomHatsSheet(api: try? env.api(), owner: room.owner, room: room.roomJID)
        }
        .sheet(isPresented: $showsQRCode) {
            ContactAddressQRSheet(name: room.title, jid: room.roomJID, uri: RoomAddress.shareURI(room.roomJID))
        }
        .sheet(isPresented: $showsInvite) {
            ContactPickerSheet(
                owner: room.owner,
                title: String(localized: "Rooms.invite.action", defaultValue: "Invite"),
                excluded: Set(room.state.members?.map(\.jid) ?? []),
                note: room.isMembersOnly && room.state.omemo?.enabled == true
                    ? String(localized: "Rooms.invite.historyNote", defaultValue: "New members cannot read encrypted messages sent before they joined")
                    : nil
            ) { jids in
                Task {
                    let failed = await room.invite(jids)
                    inviteFailures = failed
                    if failed.isEmpty {
                        room.toast = String(localized: "Rooms.invite.sent", defaultValue: "Invitations sent")
                    }
                }
            }
            .environmentObject(env)
        }
        .alert(
            String(localized: "Rooms.invite.failed", defaultValue: "Not invited"),
            isPresented: Binding(get: { !inviteFailures.isEmpty }, set: { if !$0 { inviteFailures = [:] } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(inviteFailures.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
        }
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }
}

// MARK: - Sections

private extension RoomInfoScreen {
    var headerSection: some View {
        SharedSection {
            VStack(spacing: SharedStyle.Space.x16) {
                VStack(spacing: SharedStyle.Space.x4) {
                    avatarView
                        .padding(.bottom, SharedStyle.Space.x4)
                    Text(room.title)
                        .font(SharedStyle.Fonts.title3.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    Text(room.subtitle)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                tiles
            }
            .listRowInsets(EdgeInsets())
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    var avatarView: some View {
        let icon = PeerAvatarView(avatars: env.avatars, jid: room.room, account: room.owner, iconSize: .large, letterSource: room.title)
        if room.abilities.canSetAvatar {
            PhotosPicker(selection: $avatarItem, matching: .images) { icon }
                .contextMenu {
                    Button(String(localized: "Rooms.avatar.remove", defaultValue: "Remove picture"), systemImage: "trash", role: .destructive) {
                        Task { await room.setRoomAvatar(nil) }
                    }
                }
                .accessibilityLabel(String(localized: "Rooms.avatar.change", defaultValue: "Change the group's picture"))
        } else {
            icon
        }
    }

    /// Members, Call, Invite, More: the contact page's tiles for a group.
    /// Encryption is the row under the members (muc-details.ts
    /// `#encryptionRow`), as on the web: a fifth tile left no room for its
    /// caption at the Mac panel's 320 points, and it shrank alone.
    var tiles: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Button(action: showMembers) {
                ContactActionTileLabel(systemImage: "person.2.fill", title: String(localized: "Rooms.members.title", defaultValue: "Members"))
            }
            .buttonStyle(ContactActionTileStyle())

            Button(action: startCall) {
                ContactActionTileLabel(systemImage: "phone.fill", title: String(localized: "ContactInfo.tile.call", defaultValue: "Call"))
            }
            .buttonStyle(ContactActionTileStyle())
            .disabled(!(room.isOnline && room.state.me.isPresent))

            if room.abilities.canInvite {
                Button {
                    showsInvite = true
                } label: {
                    ContactActionTileLabel(systemImage: "person.badge.plus", title: String(localized: "Rooms.invite.action", defaultValue: "Invite"))
                }
                .buttonStyle(ContactActionTileStyle())
            }

            Menu {
                moreMenu
            } label: {
                ContactActionTileLabel(systemImage: "ellipsis", title: String(localized: "ContactInfo.tile.more", defaultValue: "More"))
            }
            .buttonStyle(ContactActionTileStyle())
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// The topic, the description, the address with copy and QR, and the bookmark's autojoin.
    var factsSection: some View {
        SharedSection {
            let subject = room.state.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            if !subject.isEmpty || room.abilities.canChangeSubject {
                ContactFieldRow(
                    caption: String(localized: "Rooms.subject.title", defaultValue: "Topic"),
                    value: subject.isEmpty ? String(localized: "Rooms.subject.none", defaultValue: "No topic") : subject,
                    onCopy: { copy(subject, confirmation: String(localized: .chatCardCopied)) },
                    trailing: {
                        if room.abilities.canChangeSubject {
                            Button(action: editSubject) {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)
                            .font(SharedStyle.Fonts.glyph)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .accessibilityLabel(String(localized: "Rooms.people.changeTopic", defaultValue: "Change topic…"))
                        }
                    }
                )
            }

            if let description = room.state.info?.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
                ContactFieldRow(caption: String(localized: "Rooms.settings.description", defaultValue: "Description"), value: description) {
                    copy(description, confirmation: String(localized: .chatCardCopied))
                }
            }

            ContactFieldRow(
                caption: String(localized: "Rooms.people.address", defaultValue: "Group address"),
                value: room.roomJID,
                isAddress: true,
                onCopy: copyAddress,
                trailing: {
                    HStack(spacing: SharedStyle.Space.x12) {
                        Button(action: copyAddress) {
                            Image(systemName: "document.on.document")
                        }
                        .accessibilityLabel(String(localized: "Rooms.people.copyAddress", defaultValue: "Copy address"))

                        Button {
                            showsQRCode = true
                        } label: {
                            Image(systemName: "qrcode")
                        }
                        .accessibilityLabel(String(localized: "ContactInfo.qr.show", defaultValue: "Show QR code"))
                    }
                    .buttonStyle(.borderless)
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
            )

            if let entry = room.entry {
                InfoToggleRow(
                    title: String(localized: "Rooms.people.autojoin", defaultValue: "Join automatically"),
                    subtitle: RoomPeople.autojoinCaption(entry.autojoin),
                    isOn: Binding(get: { entry.autojoin }, set: { on in Task { await room.setAutojoin(on) } })
                )
                .disabled(!room.isOnline)
            }
        }
    }

    /// Where you stand in the group (muc-details.ts `#youCard`), which
    /// decides half of what the page offers; a visitor may ask for a voice.
    @ViewBuilder
    var youSection: some View {
        let me = room.state.me
        if !me.nick.isEmpty {
            SharedSection {
                Button(action: editNick) {
                    HStack(spacing: SharedStyle.Space.x12) {
                        if let row = ownRow {
                            RoomMemberAvatar(avatars: env.avatars, row: row, letterKey: authors.letterKey(forNick: row.displayName), owner: room.owner)
                        }
                        RoomSelfLine(
                            nick: me.nick,
                            color: authors.color(forNick: me.nick),
                            role: RoomPeople.roleLabel(me.role),
                            affiliation: RoomPeople.affiliationLabel(me.affiliation)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "pencil")
                            .font(SharedStyle.Fonts.glyph)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .accessibilityLabel(String(localized: "Rooms.people.changeNick", defaultValue: "Change my nickname…"))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if room.abilities.canRequestVoice {
                    InfoLinkRow.accent(String(localized: "Rooms.people.requestVoice", defaultValue: "Request voice"), systemImage: "mic") {
                        Task { await room.requestVoice() }
                    }
                }
            } header: {
                InfoSectionHeader(title: String(localized: "Rooms.people.you.title", defaultValue: "You in this group"))
            } footer: {
                if me.role.lowercased() == "visitor" {
                    Text(String(localized: "Rooms.people.you.visitor", defaultValue: "Visitors cannot speak here"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
    }

    /// The first few members, as the members page draws them, and the way to all of them.
    var membersSection: some View {
        let rows = room.memberRows
        return SharedSection {
            ForEach(rows.prefix(5)) { row in
                Button {
                    router.showMemberCard(row, room: room, in: modal, onMention: onMention)
                } label: {
                    RoomMemberRowView(row: row, room: room, avatars: env.avatars)
                        .equatable()
                }
                .buttonStyle(.plain)
            }
            InfoLinkRow(systemImage: "person.2", title: String(localized: "Rooms.members.all", defaultValue: "All members"), action: showMembers)
        } header: {
            InfoSectionHeader(
                title: String(localized: "Rooms.members.title", defaultValue: "Members"),
                count: max(room.state.members?.count ?? 0, room.state.occupants.count)
            )
        }
    }

    /// Encryption information (muc-details.ts `#encryptionRow`).
    var chatSection: some View {
        SharedSection {
            let line = RoomPeople.encryptionLine(room.state.omemo)
            InfoLinkRow(
                systemImage: line.isOff ? "lock.open.fill" : "lock.fill",
                tint: line.isOff ? SharedStyle.Colors.Status.orange : SharedStyle.Colors.Status.green,
                title: String(localized: "Rooms.people.encryption", defaultValue: "Encryption information"),
                subtitle: line.text,
                action: showEncryption
            )
        }
    }

    var notificationsSection: some View {
        SharedSection {
            InfoMenuRow(
                title: String(localized: "Rooms.notifications", defaultValue: "Notifications"),
                options: [
                    (.all, String(localized: "Rooms.notifications.all", defaultValue: "All messages")),
                    (.mentions, String(localized: "Rooms.notifications.mentions", defaultValue: "Mentions only")),
                    (.none, String(localized: "Rooms.notifications.none", defaultValue: "Nothing"))
                ],
                selection: Binding(
                    get: { room.notificationMode ?? .mentions },
                    set: { mode in Task { await room.setNotificationMode(mode) } }
                )
            )
            if room.mucsubSupported {
                InfoToggleRow(
                    title: String(localized: "Rooms.follow", defaultValue: "Get messages in the background"),
                    isOn: Binding(get: { room.state.subscription != nil }, set: { on in Task { await room.setFollowed(on) } })
                )
            }
        }
    }

    /// The owner's settings (muc-details.ts `#settingsRow`), the ban list and the followers.
    var managementSection: some View {
        SharedSection {
            if room.abilities.canConfigure {
                InfoLinkRow(
                    systemImage: "gearshape",
                    title: String(localized: "Rooms.people.settings", defaultValue: "Group settings"),
                    action: showSettings
                )
            }
            if room.abilities.canSeeBanList {
                InfoLinkRow(systemImage: "nosign", title: String(localized: "Rooms.banned", defaultValue: "Banned")) {
                    router.showPage(in: modal) { RoomBanListScreen(room: room) }
                }
            }
            if room.abilities.canSeeSubscribers, room.mucsubSupported {
                InfoLinkRow(systemImage: "bell.badge", title: String(localized: "Rooms.subscribers", defaultValue: "Subscribers")) {
                    router.showPage(in: modal) { RoomSubscribersScreen(room: room) }
                }
            }
        } header: {
            InfoSectionHeader(title: String(localized: "Rooms.management", defaultValue: "Management"))
        }
    }

    var dangerSection: some View {
        SharedSection {
            InfoLinkRow.destructive(String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right") {
                showsLeave = true
            }
            InfoLinkRow.destructive(String(localized: "Rooms.remove", defaultValue: "Leave and delete"), systemImage: "trash") {
                showsRemove = true
            }
            if room.abilities.canDestroy {
                InfoLinkRow.destructive(String(localized: "Rooms.destroy", defaultValue: "Delete group"), systemImage: "xmark.bin") {
                    showsDestroy = true
                }
            }
        } footer: {
            if RoomOwnership.isLastOwner(room.owner.rawValue, members: room.state.members) {
                Text(String(localized: "Rooms.leave.lastOwner", defaultValue: "You’re the only owner. Name another first, or nobody can manage the group"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    // MARK: - More

    /// The room's verbs (muc-details.ts `#roomMenu`), gated by our own role and affiliation.
    @ViewBuilder
    var moreMenu: some View {
        if let muc2Room = room.entry?.muc2Room, !muc2Room.isEmpty {
            // A MUC2 channel: its room's page, with the other channels and the voice ones.
            Button(String(localized: "Muc2.list.openRoom", defaultValue: "Room page"), systemImage: "square.stack.3d.up") {
                showMuc2Room(muc2Room)
            }
        }
        if room.abilities.canChangeSubject {
            Button(String(localized: "Rooms.people.changeTopic", defaultValue: "Change topic…"), systemImage: "pencil", action: editSubject)
        }
        if !room.state.me.nick.isEmpty {
            Button(String(localized: "Rooms.people.changeNick", defaultValue: "Change my nickname…"), systemImage: "person.text.rectangle", action: editNick)
        }
        if room.abilities.canRequestVoice {
            Button(String(localized: "Rooms.people.requestVoice", defaultValue: "Request voice"), systemImage: "mic") {
                Task { await room.requestVoice() }
            }
        }
        if room.abilities.canManageHats {
            Button(String(localized: "Rooms.hats.menu", defaultValue: "Hats…"), systemImage: "crown") { showsHats = true }
        }
        if room.abilities.canConfigure {
            Button(String(localized: "Rooms.people.settings.menu", defaultValue: "Group settings…"), systemImage: "gearshape", action: showSettings)
        }
        if !room.isMembersOnly {
            ShareLink(item: RoomAddress.shareURI(room.roomJID)) {
                Label(String(localized: "Rooms.share", defaultValue: "Share link"), systemImage: "square.and.arrow.up")
            }
        }
        Section {
            Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                showsLeave = true
            }
            if room.abilities.canDestroy {
                Button(String(localized: "Rooms.destroy", defaultValue: "Delete group"), systemImage: "xmark.bin", role: .destructive) {
                    showsDestroy = true
                }
            }
        }
    }

    // MARK: - Actions

    /// Our own row, for our picture and dot.
    var ownRow: RoomPresentation.MemberRow? {
        room.memberRows.first(where: \.isSelf)
    }

    func editSubject() {
        subjectDraft = room.state.subject
        editingSubject = true
    }

    func editNick() {
        nickDraft = room.state.me.nick
        editingNick = true
    }

    /// The members: the next page of the modal this page is in, or of the
    /// wide window's info panel, as Telegram for macOS opens them in its
    /// info column. A Mention there goes back, and the chat's field takes
    /// the nick.
    func showMuc2Room(_ muc2Room: String) {
        if modal == nil {
            router.showScreen(.push) { [env, owner = room.owner] _ in
                Muc2RoomScreen(env: env, owner: owner, room: muc2Room)
            }
            return
        }
        router.showModal(in: modal, size: .list) { [env, owner = room.owner] in
            Muc2RoomScreen(env: env, owner: owner, room: muc2Room)
                .environmentObject(env)
        }
    }

    func showMembers() {
        if modal == nil {
            router.showScreen(.push) { [room, env, onMention] _ in
                RoomMembersScreen(room: room, env: env, onMention: onMention)
            }
            return
        }
        router.showModal(in: modal, size: .list) { [room, env, onMention] in
            RoomMembersScreen(room: room, env: env, onMention: onMention)
        }
    }

    func showSettings() {
        router.showPage(in: modal) { RoomEditScreen(room: room) }
    }

    func showEncryption() {
        router.showEncryption(.room(room), env: env, from: modal, isWideWindow: isWideWindow)
    }

    func startCall() {
        Task {
            let started = room.state.call.active
                ? await room.joinCall(video: false)
                : await room.startCall(video: false)
            if started {
                showCall()
            } else if room.clearCallAsk != nil {
                // libtacky 1.3.0-rc9: a call that could not be encrypted waits for the user's yes.
                router.askCallWithoutEncryption(
                    onYes: {
                        Task {
                            if await room.callWithoutEncryption() { showCall() }
                        }
                    },
                    onNo: { room.clearCallAsk = nil }
                )
            }
        }
    }

    func showCall() {
        router.showScreen(.fullScreenCover) { _ in GroupCallScreen(room: room) }
    }

    func copyAddress() {
        copy(room.roomJID, confirmation: String(localized: "Rooms.people.copied", defaultValue: "Address copied"))
    }

    func copy(_ value: String, confirmation: String) {
        UIPasteboard.general.string = value
        router.showStatusToast(.normal(iconName: "document.on.document", title: confirmation))
    }
}

/// A picked picture as the PNG a room's vCard takes (at most 512 px a side).
@MainActor
enum RoomAvatarEncoding {
    static func png(from data: Data, edge: CGFloat = 512) -> Data? {
        guard let image = AvatarService.sourceImage(data) else { return nil }
        let scale = min(1, edge / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
