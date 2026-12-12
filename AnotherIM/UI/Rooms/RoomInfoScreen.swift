import PhotosUI
import SwiftfulRouting
import SwiftUI
import UIKit

/// A group's card on the kit, laid out as the contact's card is (web's muc-details.ts): the picture (changed by a
/// tap where we may), the name and the head count, the actions Members, Call, Invite and More; the topic, the
/// description, the address with copy and QR, Join automatically; where we stand in it; the first members and all of
/// them; encryption and the chat's media; notifications; the owner's and admins' pages; Leave, Leave and delete,
/// Delete group. The bar takes the group once the head has scrolled away.
struct RoomInfoScreen: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isWideWindow) private var isWideWindow
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    /// the nicks' colours, for the rows drawn from values
    @ObservedObject private var authors: RoomAuthorsModel
    /// "@nick" into the chat's field, handed on to the members and the cards
    var onMention: ((String) -> Void)?

    @State private var subjectDraft = ""
    @State private var nickDraft = ""
    @State private var editingSubject = false
    @State private var editingNick = false
    @State private var showsInvite = false
    @State private var showsQRCode = false
    @State private var showsDestroy = false
    @State private var destroyConfirmation = ""
    @State private var showsRemove = false
    @State private var showsLeave = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var inviteFailures: [String: String] = [:]
    @State private var showsHats = false
    @State private var sharing: String?

    init(room: RoomViewModel, onMention: ((String) -> Void)? = nil) {
        self.room = room
        _authors = ObservedObject(wrappedValue: room.authors)
        self.onMention = onMention
    }

    var body: some View {
        KitForm {
            headSection
            factsSection
            youSection
            membersSection
            chatSection
            notificationsSection
            managementSection
            leaveSection
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(String(localized: "Rooms.info.title", defaultValue: "Group info"), peer: barPeer)
        .task { await room.start() }
        .onDisappear { room.stop() }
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
        .sheet(isPresented: $showsHats) {
            RoomHatsSheet(api: try? env.api(), owner: room.owner, room: room.roomJID)
        }
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
            KitActivitySheet(items: [sharing ?? ""])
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
        .roomInviteFailures($inviteFailures)
        .modifier(RoomInfoQuestions(
            room: room,
            subjectDraft: $subjectDraft,
            nickDraft: $nickDraft,
            editingSubject: $editingSubject,
            editingNick: $editingNick,
            showsDestroy: $showsDestroy,
            destroyConfirmation: $destroyConfirmation,
            showsRemove: $showsRemove,
            showsLeave: $showsLeave
        ))
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }
}

// MARK: - Sections

private extension RoomInfoScreen {
    var barPeer: KitPagePeer {
        KitPagePeer(
            name: room.title,
            line: .room(subtitle: room.subtitle, typists: []),
            avatar: AnyView(KitAvatar(avatars: env.avatars, jid: room.room, account: room.owner, size: .small, name: room.title, isRoom: true))
        )
    }

    var headSection: some View {
        Section {
            KitProfileHead(
                name: room.title,
                picture: { picture },
                below: {
                    VStack(spacing: SharedStyle.Space.x16) {
                        Text(room.subtitle)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        actions
                    }
                }
            )
        }
    }

    @ViewBuilder
    var picture: some View {
        let avatar = KitAvatar(avatars: env.avatars, jid: room.room, account: room.owner, size: .large, name: room.title, isRoom: true)
        if room.abilities.canSetAvatar {
            PhotosPicker(selection: $avatarItem, matching: .images) {
                avatar
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(SharedStyle.Fonts.footnote)
                            .foregroundStyle(.white)
                            .padding(SharedStyle.Space.x6)
                            .background(SharedStyle.Colors.Elements.activeFill, in: Circle())
                            .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2))
                            .accessibilityHidden(true)
                    }
            }
            .buttonStyle(.plain)
            .kitHoldMenu {
                [.item(KitMenuItem(id: "avatar.remove", title: String(localized: "Rooms.avatar.remove", defaultValue: "Remove picture"), systemImage: "trash", role: .destructive) {
                    Task { await room.setRoomAvatar(nil) }
                })]
            }
            .accessibilityLabel(String(localized: "Rooms.avatar.change", defaultValue: "Change the group's picture"))
        } else {
            avatar
        }
    }

    /// Members, Call, Invite and More; encryption is a row under the members, as on the web, so four share a phone's
    /// width
    var actions: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            KitActionButton(systemImage: "person.2", title: String(localized: "Rooms.members.title", defaultValue: "Members"), action: showMembers)
            KitActionButton(systemImage: "phone", title: String(localized: "ContactInfo.tile.call", defaultValue: "Call"), action: startCall)
                .disabled(!canCall)
                .opacity(canCall ? 1 : SharedStyle.Dim.muted)
            if room.abilities.canInvite {
                KitActionButton(systemImage: "person.badge.plus", title: String(localized: "Rooms.invite.action", defaultValue: "Invite")) {
                    showsInvite = true
                }
            }
            KitMenuButton(entries: { moreMenu }, identifier: "room.tile.more", label: {
                KitActionFace(systemImage: "ellipsis", title: String(localized: "ContactInfo.tile.more", defaultValue: "More"))
            })
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .fixedSize(horizontal: false, vertical: true)
    }

    var canCall: Bool {
        room.isOnline && room.state.me.isPresent
    }

    /// the topic, the description, the address with copy and QR, and the bookmark's autojoin
    var factsSection: some View {
        Section {
            let subject = room.state.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            if !subject.isEmpty || room.abilities.canChangeSubject {
                KitFactRow(
                    caption: String(localized: "Rooms.subject.title", defaultValue: "Topic"),
                    value: subject.isEmpty ? String(localized: "Rooms.subject.none", defaultValue: "No topic") : subject,
                    onCopy: { copy(subject, confirmation: String(localized: .chatCardCopied)) },
                    trailing: {
                        if room.abilities.canChangeSubject {
                            KitBarButton(systemImage: "pencil", label: String(localized: "Rooms.people.changeTopic", defaultValue: "Change topic…"), action: editSubject)
                        }
                    }
                )
            }
            if let description = room.state.info?.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
                KitFactRow(caption: String(localized: "Rooms.settings.description", defaultValue: "Description"), value: description) {
                    copy(description, confirmation: String(localized: .chatCardCopied))
                }
            }
            KitFactRow(
                caption: String(localized: "Rooms.people.address", defaultValue: "Group address"),
                value: room.roomJID,
                isAddress: true,
                onCopy: copyAddress
            ) {
                KitBarButton(systemImage: "document.on.document", label: String(localized: "Rooms.people.copyAddress", defaultValue: "Copy address"), action: copyAddress)
                KitBarButton(systemImage: "qrcode", label: String(localized: "ContactInfo.qr.show", defaultValue: "Show QR code")) {
                    showsQRCode = true
                }
            }
            if let entry = room.entry {
                KitToggleRow(
                    title: String(localized: "Rooms.people.autojoin", defaultValue: "Join automatically"),
                    subtitle: RoomPeople.autojoinCaption(entry.autojoin),
                    isOn: Binding(get: { entry.autojoin }, set: { on in Task { await room.setAutojoin(on) } })
                )
                .disabled(!room.isOnline)
            }
        }
    }

    /// where we stand in the group (web's `#youCard`), which decides half of what the page offers; a visitor may ask
    /// for a voice
    @ViewBuilder
    var youSection: some View {
        let me = room.state.me
        if !me.nick.isEmpty {
            KitSection(
                title: String(localized: "Rooms.people.you.title", defaultValue: "You in this group"),
                note: me.role.lowercased() == "visitor" ? String(localized: "Rooms.people.you.visitor", defaultValue: "Visitors cannot speak here") : nil
            ) {
                KitNavigationRow(action: editNick) {
                    HStack(spacing: SharedStyle.Space.x12) {
                        if let row = room.memberRows.first(where: \.isSelf) {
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
                            .font(SharedStyle.Fonts.body.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
                }
                .accessibilityHint(String(localized: "Rooms.people.changeNick", defaultValue: "Change my nickname…"))
                if room.abilities.canRequestVoice {
                    KitActionRow(title: String(localized: "Rooms.people.requestVoice", defaultValue: "Request voice"), systemImage: "mic") {
                        Task { await room.requestVoice() }
                    }
                }
            }
        }
    }

    /// the first few members as the members page draws them, and all of them
    var membersSection: some View {
        Section {
            ForEach(room.memberRows.prefix(5)) { row in
                KitNavigationRow {
                    router.showMemberCard(row, room: room, in: modal, onMention: onMention)
                } label: {
                    RoomMemberRowView(row: row, room: room, avatars: env.avatars)
                        .equatable()
                }
            }
            KitNavigationRow(action: showMembers) {
                KitRow(title: String(localized: "Rooms.members.all", defaultValue: "All members"), showsChevron: true) {
                    KitIconTile(systemImage: "person.2", tint: Color(.systemBlue))
                } trailing: {
                    EmptyView()
                }
            }
        } header: {
            KitSectionHeader(
                title: String(localized: "Rooms.members.title", defaultValue: "Members"),
                count: max(room.state.members?.count ?? 0, room.state.occupants.count)
            )
        }
    }

    /// encryption information (web's `#encryptionRow`): the padlock green while on, orange while off; the chat's media
    var chatSection: some View {
        Section {
            let line = RoomPeople.encryptionLine(room.state.omemo)
            KitNavigationRow(action: showEncryption) {
                KitRow(
                    String(localized: "Rooms.people.encryption", defaultValue: "Encryption information"),
                    systemImage: line.isOff ? "lock.open" : "lock",
                    tint: line.isOff ? Color(.systemOrange) : Color(.systemGreen),
                    subtitle: line.text,
                    showsChevron: true
                )
            }
            .accessibilityIdentifier("room.encryption")
            KitNavigationRow {
                router.showPage(in: modal) {
                    ContactAttachmentsScreen(viewModel: .init(appEnv: env, owner: room.owner, peerJID: room.room, chatJID: room.chatJID))
                }
            } label: {
                KitRow(String(localized: .contactInfoAttachmentsTitle), systemImage: "photo.on.rectangle.angled", tint: Color(.systemBlue), showsChevron: true)
            }
        }
    }

    var notificationsSection: some View {
        Section {
            let mode = room.notificationMode ?? .mentions
            KitPickerRow(
                title: String(localized: "Rooms.notifications", defaultValue: "Notifications"),
                value: Self.notificationTitle(mode),
                selection: Binding(get: { mode }, set: { mode in Task { await room.setNotificationMode(mode) } }),
                leading: { KitIconTile(systemImage: "bell", tint: Color(.systemRed)) },
                options: {
                    ForEach([RoomPresentation.NotificationMode.all, .mentions, .none], id: \.self) { mode in
                        Text(Self.notificationTitle(mode)).tag(mode)
                    }
                }
            )
            if room.mucsubSupported {
                KitToggleRow(
                    title: String(localized: "Rooms.follow", defaultValue: "Get messages in the background"),
                    systemImage: "tray.and.arrow.down",
                    tint: Color(.systemRed),
                    isOn: Binding(get: { room.state.subscription != nil }, set: { on in Task { await room.setFollowed(on) } })
                )
            }
        }
    }

    static func notificationTitle(_ mode: RoomPresentation.NotificationMode) -> String {
        switch mode {
        case .all: String(localized: "Rooms.notifications.all", defaultValue: "All messages")
        case .mentions: String(localized: "Rooms.notifications.mentions", defaultValue: "Mentions only")
        case .none: String(localized: "Rooms.notifications.none", defaultValue: "Nothing")
        }
    }

    /// the owner's settings (web's `#settingsRow`), the banned and the followers
    @ViewBuilder
    var managementSection: some View {
        if room.abilities.canConfigure || room.abilities.canSeeBanList || room.abilities.canManageHats || !(room.entry?.muc2Room ?? "").isEmpty {
            KitSection(title: String(localized: "Rooms.management", defaultValue: "Management")) {
                if room.abilities.canConfigure {
                    managementRow(String(localized: "Rooms.people.settings", defaultValue: "Group settings"), systemImage: "gearshape", tint: Color(.systemGray), action: showSettings)
                }
                if room.abilities.canSeeBanList {
                    managementRow(String(localized: "Rooms.banned", defaultValue: "Banned"), systemImage: "nosign", tint: Color(.systemOrange)) {
                        router.showPage(in: modal) { RoomBanListScreen(room: room) }
                    }
                }
                if room.abilities.canManageHats {
                    managementRow(String(localized: "Rooms.hats.title", defaultValue: "Hats"), systemImage: "crown", tint: Color(.systemOrange)) {
                        showsHats = true
                    }
                }
                // a channel's room: its other channels, its voice channels, its invites
                if let muc2Room = room.entry?.muc2Room, !muc2Room.isEmpty {
                    managementRow(String(localized: "Muc2.list.openRoom", defaultValue: "Room page"), systemImage: "square.stack.3d.up", tint: Color(.systemBlue)) {
                        router.showPage(in: modal) { Muc2RoomScreen(env: env, owner: room.owner, room: muc2Room) }
                    }
                }
                if room.abilities.canSeeSubscribers, room.mucsubSupported {
                    managementRow(String(localized: "Rooms.subscribers", defaultValue: "Subscribers"), systemImage: "bell.badge", tint: Color(.systemBlue)) {
                        router.showPage(in: modal) { RoomSubscribersScreen(room: room) }
                    }
                }
            }
        }
    }

    func managementRow(_ title: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
        KitNavigationRow(action: action) {
            KitRow(title, systemImage: systemImage, tint: tint, showsChevron: true)
        }
    }

    var leaveSection: some View {
        KitSection(note: RoomOwnership.isLastOwner(room.owner.rawValue, members: room.state.members)
            ? String(localized: "Rooms.leave.lastOwner", defaultValue: "You’re the only owner. Name another first, or nobody can manage the group")
            : nil) {
            KitActionRow(title: String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                showsLeave = true
            }
            KitActionRow(title: String(localized: "Rooms.remove", defaultValue: "Leave and delete"), systemImage: "trash", role: .destructive) {
                showsRemove = true
            }
            if room.abilities.canDestroy {
                KitActionRow(title: String(localized: "Rooms.destroy", defaultValue: "Delete group"), systemImage: "xmark.bin", role: .destructive) {
                    showsDestroy = true
                }
            }
        }
    }

    /// the group's verbs (web's `#roomMenu`), gated by our own role and affiliation
    var moreMenu: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if room.abilities.canChangeSubject {
            entries.append(.item(KitMenuItem(id: "topic", title: String(localized: "Rooms.people.changeTopic", defaultValue: "Change topic…"), systemImage: "pencil", action: editSubject)))
        }
        if !room.state.me.nick.isEmpty {
            entries.append(.item(KitMenuItem(id: "nick", title: String(localized: "Rooms.people.changeNick", defaultValue: "Change my nickname…"), systemImage: "person.text.rectangle", action: editNick)))
        }
        if room.abilities.canRequestVoice {
            entries.append(.item(KitMenuItem(id: "voice", title: String(localized: "Rooms.people.requestVoice", defaultValue: "Request voice"), systemImage: "mic") {
                Task { await room.requestVoice() }
            }))
        }
        if room.abilities.canConfigure {
            entries.append(.item(KitMenuItem(id: "settings", title: String(localized: "Rooms.people.settings.menu", defaultValue: "Group settings…"), systemImage: "gearshape", action: showSettings)))
        }
        if !room.isMembersOnly {
            let uri = RoomAddress.shareURI(room.roomJID)
            entries.append(.item(KitMenuItem(id: "share", title: String(localized: "Rooms.share", defaultValue: "Share link"), systemImage: "square.and.arrow.up") {
                sharing = uri
            }))
        }
        entries.append(.separator("leave"))
        entries.append(.item(KitMenuItem(id: "leave", title: String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            showsLeave = true
        }))
        if room.abilities.canDestroy {
            entries.append(.item(KitMenuItem(id: "destroy", title: String(localized: "Rooms.destroy", defaultValue: "Delete group"), systemImage: "xmark.bin", role: .destructive) {
                showsDestroy = true
            }))
        }
        return entries
    }

    // MARK: - Actions

    func editSubject() {
        subjectDraft = room.state.subject
        editingSubject = true
    }

    func editNick() {
        nickDraft = room.state.me.nick
        editingNick = true
    }

    /// the members: the next page of the stack, or of the modal this page is in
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
                // libtacky 1.3.0-rc9: a call that could not be encrypted waits for the user's yes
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

/// The card's questions: the topic, our nick, leaving, removing, deleting the group with its name typed back.
private struct RoomInfoQuestions: ViewModifier {
    @ObservedObject var room: RoomViewModel
    @Binding var subjectDraft: String
    @Binding var nickDraft: String
    @Binding var editingSubject: Bool
    @Binding var editingNick: Bool
    @Binding var showsDestroy: Bool
    @Binding var destroyConfirmation: String
    @Binding var showsRemove: Bool
    @Binding var showsLeave: Bool

    func body(content: Content) -> some View {
        content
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
