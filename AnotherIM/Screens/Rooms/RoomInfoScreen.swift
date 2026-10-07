import PhotosUI
import SwiftfulRouting
import SwiftUI
import UIKit

/// The group's page (GROUPCHATS-SPEC.md §5.5): picture, name, address,
/// description and subject; call, notifications, invite; the first members;
/// media; security; our nick; management for admins; leave, delete.
struct RoomInfoScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @ObservedObject var room: RoomViewModel

    @State private var subjectDraft = ""
    @State private var nickDraft = ""
    @State private var editingSubject = false
    @State private var editingNick = false
    @State private var showsInvite = false
    @State private var showsDestroy = false
    @State private var destroyConfirmation = ""
    @State private var showsRemove = false
    @State private var showsLeave = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var inviteFailures: [String: String] = [:]

    var body: some View {
        Form {
            headerSection
            actionsSection
            membersSection
            mediaSection
            notificationsSection
            securitySection
            mySection
            if room.abilities.canManageMembers || room.abilities.canConfigure {
                managementSection
            }
            dangerSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Rooms.info.title", defaultValue: "Group info"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) {
                    router.dismissScreen()
                }
            }
        )
        .task {
            await room.start()
            await avatars.request(room.room, account: room.owner)
        }
        .onDisappear {
            room.stop()
        }
        .onChange(of: room.didForget) { _, forgot in
            if forgot { router.dismissScreenStack() }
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
                    room.lastError = String(localized: "Rooms.destroy.mismatch", defaultValue: "The name did not match; nothing was deleted.")
                    return
                }
                Task { await room.destroy(reason: nil) }
            }
        } message: {
            Text(String(localized: "Rooms.destroy.message", defaultValue: "The group is deleted for everyone, for good. Type its name to confirm."))
        }
        .alert(String(localized: "Rooms.leave", defaultValue: "Leave group"), isPresented: $showsLeave) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), role: .destructive) {
                Task { await room.leave() }
            }
        } message: {
            Text(RoomOwnership.isLastOwner(room.owner.rawValue, members: room.state.members)
                ? String(localized: "Rooms.leave.lastOwner", defaultValue: "You are the group's only owner: name another owner first, or nobody will be able to manage it.")
                : String(localized: "Rooms.leave.message", defaultValue: "You will stop getting messages from this group. Its history stays on this device."))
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
            Text(String(localized: "Rooms.remove.message", defaultValue: "The group is removed from all your devices."))
        }
        .sheet(isPresented: $showsInvite) {
            ContactPickerSheet(
                owner: room.owner,
                title: String(localized: "Rooms.invite.action", defaultValue: "Invite"),
                excluded: Set(room.state.members?.map(\.jid) ?? []),
                note: room.isMembersOnly && room.state.omemo?.enabled == true
                    ? String(localized: "Rooms.invite.historyNote", defaultValue: "New members cannot read encrypted messages sent before they joined.")
                    : nil
            ) { jids in
                Task {
                    let failed = await room.invite(jids)
                    inviteFailures = failed
                    if failed.isEmpty {
                        room.toast = String(localized: "Rooms.invite.sent", defaultValue: "Invitations sent.")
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

private extension RoomInfoScreen {
    var headerSection: some View {
        Section {
            VStack(spacing: SharedStyle.Spacing.default) {
                avatarView
                Text(room.title)
                    .font(SharedStyle.Fonts.head2semibold)
                    .multilineTextAlignment(.center)
                Button {
                    UIPasteboard.general.string = room.roomJID
                    router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: .contactInfoCopyJidConfirmation)))
                } label: {
                    Text(room.roomJID)
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .buttonStyle(.plain)
                if let description = room.state.info?.description, !description.isEmpty {
                    Text(description)
                        .font(SharedStyle.Fonts.body3)
                        .multilineTextAlignment(.center)
                }
                Text(room.subtitle)
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Padding.small)
            if !room.state.subject.isEmpty || room.abilities.canChangeSubject {
                Button {
                    guard room.abilities.canChangeSubject else { return }
                    subjectDraft = room.state.subject
                    editingSubject = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Rooms.subject.title", defaultValue: "Topic"))
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        Text(room.state.subject.isEmpty ? String(localized: "Rooms.subject.none", defaultValue: "No topic") : room.state.subject)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                }
            }
        }
    }

    @ViewBuilder
    var avatarView: some View {
        let icon = SharedAvatarView(iconType: avatars.iconType(for: room.room, account: room.owner), iconSize: .profile, letterSource: room.title)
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

    var actionsSection: some View {
        Section {
            if room.isOnline, room.state.me.isPresent {
                Button(String(localized: "Rooms.call.start", defaultValue: "Group call"), systemImage: "phone") {
                    Task {
                        let started = room.state.call.active
                            ? await room.joinCall(video: false)
                            : await room.startCall(video: false)
                        if started {
                            router.showScreen(.fullScreenCover) { _ in GroupCallScreen(room: room) }
                        }
                    }
                }
            }
            if room.abilities.canInvite {
                Button(String(localized: "Rooms.invite.action", defaultValue: "Invite"), systemImage: "person.badge.plus") {
                    showsInvite = true
                }
            }
            if !room.isMembersOnly {
                ShareLink(item: RoomAddress.shareURI(room.roomJID)) {
                    Label(String(localized: "Rooms.share", defaultValue: "Share link"), systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    var membersSection: some View {
        Section {
            ForEach(room.state.sortedOccupants.prefix(5), id: \.nick) { occupant in
                HStack {
                    Text(occupant.nick)
                    Spacer()
                    if let badge = RoomRankBadge.title(RoomRank(affiliation: occupant.affiliation ?? "", role: occupant.role ?? "")) {
                        Text(badge)
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
            Button(String(localized: "Rooms.members.all", defaultValue: "All members")) {
                router.showScreen(.push) { _ in RoomMembersScreen(room: room) }
            }
        } header: {
            Text(String(localized: "Rooms.members.count", defaultValue: "Members (\(max(room.state.members?.count ?? 0, room.state.occupants.count)))"))
        }
    }

    var mediaSection: some View {
        Section {
            Button(String(localized: "Rooms.media", defaultValue: "Media, files and links"), systemImage: "photo.on.rectangle") {
                router.showScreen(.push) { _ in
                    ContactAttachmentsScreen(viewModel: .init(appEnv: env, owner: room.owner, peerJID: room.room, chatJID: room.chatJID))
                }
            }
        }
    }

    var notificationsSection: some View {
        Section {
            Picker(
                String(localized: "Rooms.notifications", defaultValue: "Notifications"),
                selection: Binding(
                    get: { room.notificationMode ?? .init(wire: "", membersOnly: room.isMembersOnly) },
                    set: { mode in Task { await room.setNotificationMode(mode) } }
                )
            ) {
                Text(String(localized: "Rooms.notifications.all", defaultValue: "All messages")).tag(RoomPresentation.NotificationMode.all)
                Text(String(localized: "Rooms.notifications.mentions", defaultValue: "Mentions only")).tag(RoomPresentation.NotificationMode.mentions)
                Text(String(localized: "Rooms.notifications.none", defaultValue: "Nothing")).tag(RoomPresentation.NotificationMode.none)
            }
            if room.mucsubSupported {
                Toggle(
                    String(localized: "Rooms.follow", defaultValue: "Get messages in the background"),
                    isOn: Binding(get: { room.state.subscription != nil }, set: { on in Task { await room.setFollowed(on) } })
                )
            }
        } footer: {
            if room.mucsubSupported {
                Text(String(localized: "Rooms.follow.footer", defaultValue: "The server keeps this device subscribed, so messages arrive as notifications even while the app is closed."))
            }
        }
    }

    var securitySection: some View {
        Section {
            Button {
                router.showScreen(.push) { _ in RoomEncryptionScreen(room: room) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: .omemoSecurityTitle))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Text(RoomPresentation.encryptionSummary(room.state.omemo))
                        .font(SharedStyle.Fonts.body4)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
    }

    var mySection: some View {
        Section {
            Button {
                nickDraft = room.state.me.nick
                editingNick = true
            } label: {
                HStack {
                    Text(String(localized: "Rooms.nick.title", defaultValue: "Your nickname in this group"))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Spacer()
                    Text(room.state.me.nick)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
    }

    var managementSection: some View {
        Section {
            if room.abilities.canConfigure {
                Button(String(localized: "Rooms.edit", defaultValue: "Edit group"), systemImage: "slider.horizontal.3") {
                    router.showScreen(.push) { _ in RoomEditScreen(room: room) }
                }
            }
            if room.abilities.canSeeBanList {
                Button(String(localized: "Rooms.banned", defaultValue: "Banned"), systemImage: "hand.raised") {
                    router.showScreen(.push) { _ in RoomBanListScreen(room: room) }
                }
            }
            if room.abilities.canSeeSubscribers, room.mucsubSupported {
                Button(String(localized: "Rooms.subscribers", defaultValue: "Subscribers"), systemImage: "bell.badge") {
                    router.showScreen(.push) { _ in RoomSubscribersScreen(room: room) }
                }
            }
        } header: {
            Text(String(localized: "Rooms.management", defaultValue: "Management"))
        }
    }

    var dangerSection: some View {
        Section {
            Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), role: .destructive) {
                showsLeave = true
            }
            Button(String(localized: "Rooms.remove", defaultValue: "Leave and delete"), role: .destructive) {
                showsRemove = true
            }
            if room.abilities.canDestroy {
                Button(String(localized: "Rooms.destroy", defaultValue: "Delete group"), role: .destructive) {
                    showsDestroy = true
                }
            }
        } footer: {
            if RoomOwnership.isLastOwner(room.owner.rawValue, members: room.state.members) {
                Text(String(localized: "Rooms.leave.lastOwner", defaultValue: "You are the group's only owner: name another owner first, or nobody will be able to manage it."))
            }
        }
    }
}

/// A picked picture as the PNG a room's vCard takes (at most 512 px a side).
@MainActor
enum RoomAvatarEncoding {
    static func png(from data: Data, edge: CGFloat = 512) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, edge / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
