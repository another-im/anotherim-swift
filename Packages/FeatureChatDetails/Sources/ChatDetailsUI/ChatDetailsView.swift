import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ChatDetailsCore
import SwiftUI

/// A chat's details: an inspector beside the chat on the Mac and a wide
/// iPad, a page pushed after it on a phone. The contact or the room at the
/// top, calls and mute as tiles, then what the roster or the room says,
/// encryption, the room's people (each a card of what we may do to them),
/// its running for those who may, and the ways out. What belongs to another
/// feature is the shell's: a call, the keys to review, the invitation
/// picker, the media, a chat with someone. `focus`, a nick, opens that
/// person's card once the room is read (a sender tapped in the chat).
public struct ChatDetailsView: View {
    /// The invitation picker: who is in the room already (bare addresses, not
    /// to be offered), a note to show over the list, and where the chosen go.
    public typealias InvitePicker = (_ members: [String], _ note: Text?, _ onDone: @escaping ([String]) -> Void) -> AnyView

    @State private var model: ChatDetailsModel
    let onCall: ((Bool) -> Void)?
    let onSecurity: (() -> Void)?
    let invitePicker: InvitePicker?
    /// The chat's media (the shell's, from the media feature), under the top.
    let media: AnyView?
    /// Open the chat with someone (a room's member, by address).
    let onMessage: ((String) -> Void)?
    let onGone: () -> Void
    let focus: String?

    @State private var rosterName = ""
    @FocusState private var editsName: Bool
    @State private var focused = false
    @State private var editing: Edit?
    @State private var draft = ""
    @State private var confirming: Confirm?
    @State private var inviting = false
    @State private var member: MemberTarget?
    @State private var showsSettings = false
    @State private var showsBanned = false
    @State private var destroying = false
    @State private var reason = ""

    private enum Edit: Identifiable {
        case subject, nick
        var id: Self { self }
    }

    private enum Confirm: Identifiable {
        case removeContact, block, leave, removeRoom, stopSharing, encryptionOff
        var id: Self { self }
    }

    public init(
        model: ChatDetailsModel, onCall: ((Bool) -> Void)? = nil, onSecurity: (() -> Void)? = nil,
        invitePicker: InvitePicker? = nil, media: AnyView? = nil,
        onMessage: ((String) -> Void)? = nil, onGone: @escaping () -> Void = {}, focus: String? = nil
    ) {
        _model = State(initialValue: model)
        (self.onCall, self.onSecurity, self.invitePicker, self.media) = (onCall, onSecurity, invitePicker, media)
        (self.onMessage, self.onGone, self.focus) = (onMessage, onGone, focus)
    }

    private var header: ChatHeader { model.header }
    private var details: ChatDetails { model.details }

    public var body: some View {
        Form {
            top
            if !header.isSelf { info }
            if let media { media }
            if let room = details.room { roomSection(room) }
            if let contact = details.contact { contactSections(contact) }
            if !header.isSelf { encryption }
            if header.isRoom { members }
            if let room = details.room { running(room) }
            exits
        }
        .formStyle(.grouped)
        .navigationTitle(header.isRoom ? Text("Group info", bundle: .module) : Text("Info", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.follow() }
        .onChange(of: details.contact?.rosterName, initial: true) { _, name in rosterName = name ?? "" }
        .onChange(of: model.isGone) { _, gone in if gone { onGone() } }
        .onChange(of: model.details, initial: true) { openFocusedCard() }
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .alert(Text("Not invited", bundle: .module), isPresented: Binding(get: { !model.refused.isEmpty }, set: { if !$0 { model.refused = [:] } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.refused.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
        }
        .alert(editTitle, isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { edit in
            TextField(text: $draft) { Text(edit == .subject ? "Topic" : "Nickname", bundle: .module) }
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button {
                let text = draft
                Task { edit == .subject ? await model.setSubject(text) : await model.setNick(text) }
            } label: { Text("Save", bundle: .module) }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { confirm in
            Button(role: .destructive) {
                Task {
                    switch confirm {
                    case .removeContact: await model.removeContact()
                    case .block: await model.setBlocked(true)
                    case .leave: await model.leave()
                    case .removeRoom: await model.removeRoom()
                    case .stopSharing: await model.setSharing(false)
                    case .encryptionOff: await model.setEncrypted(false)
                    }
                }
            } label: { confirmAction(confirm) }
        } message: { confirm in
            confirmMessage(confirm)
        }
        .sheet(isPresented: $inviting) {
            invitePicker?(model.memberJIDs, inviteNote) { jids in Task { await model.invite(jids) } }
        }
        .sheet(item: $member) { target in
            MemberCard(target: target, model: model, onMessage: onMessage)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsSettings) { RoomSettingsSheet(model: model) }
        .sheet(isPresented: $showsBanned) { BannedSheet(model: model) }
        .alert(Text("Delete \(header.title) for everyone?", bundle: .module), isPresented: $destroying) {
            TextField(text: $reason) { Text("Reason (optional)", bundle: .module) }
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button(role: .destructive) {
                let reason = reason
                Task { await model.destroyRoom(reason: reason) }
            } label: { Text("Delete", bundle: .module) }
        } message: {
            Text("The group closes for all its members.", bundle: .module)
        }
    }

    // MARK: Top

    private var top: some View {
        Section {
            VStack(spacing: Space.small) {
                if details.room?.canSetAvatar == true {
                    EditableAvatar(
                        avatar, size: AvatarSize.profile,
                        onPick: { data in Task { await model.setRoomAvatar(data) } },
                        onRemove: { Task { await model.setRoomAvatar(nil) } }
                    )
                    Text(verbatim: header.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    Text(verbatim: model.chat.jid).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    PeerHeader(
                        Text(verbatim: header.title), subtitle: header.isSelf ? nil : Text(verbatim: model.chat.jid),
                        avatar: avatar, size: .large
                    )
                }
                if let status { status.font(.subheadline).foregroundStyle(.secondary) }
                if let words = details.contact?.status, !words.isEmpty {
                    Text(verbatim: words).font(.subheadline).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .textSelection(.enabled)
            if !header.isSelf { tiles }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var tiles: some View {
        HStack(spacing: Space.small) {
            if let onCall, header.callable, !header.isRoom, header.lock != .blocked {
                ActionButton(Text("Audio", bundle: .module), systemImage: "phone") { onCall(false) }
                ActionButton(Text("Video", bundle: .module), systemImage: "video") { onCall(true) }
            }
            ActionMenu(muteTitle, systemImage: muteSymbol) {
                MuteMenu(
                    isMuted: details.mute != nil, level: details.notify, inline: true,
                    onMute: { duration in Task { await model.mute(duration) } },
                    onNotify: { level in Task { await model.setNotify(level) } }
                )
            }
        }
    }

    /// A room that tells of mentions only is muted on the wire; it says so.
    private var muteTitle: Text {
        if details.notify == .mentions { return Text("Mentions", bundle: .module) }
        return details.mute == nil ? Text("Mute", bundle: .module) : Text("Muted", bundle: .module)
    }

    private var muteSymbol: String {
        if details.notify == .mentions { return "at" }
        return details.mute == nil ? "bell" : "bell.slash"
    }

    private var avatar: Avatar {
        Avatar(name: header.title, jid: model.chat.jid, account: model.chat.account, shape: header.isRoom ? .room : .person, presence: presence)
    }

    private var presence: Presence? {
        if case .presence(let presence) = header.status { return presence }
        return nil
    }

    private var status: Text? {
        switch header.status {
        case .presence(.online): Text("online", bundle: .module)
        case .presence(.away): Text("away", bundle: .module)
        case .presence(.busy): Text("busy", bundle: .module)
        case .presence(.offline): Text("offline", bundle: .module)
        case .lastSeen(let date): Text(verbatim: TimeText().lastSeen(date))
        case .members(let count): Text("\(count) members", bundle: .module)
        case .none: nil
        }
    }

    /// Which of our accounts this is, the address to copy, the picture to fetch again.
    private var info: some View {
        Section {
            LabeledContent { Text(verbatim: model.chat.account) } label: { Text("Account", bundle: .module) }
            Button { PlatformPasteboard.copy(model.chat.jid) } label: {
                Label { Text("Copy address", bundle: .module) } icon: { Image(systemName: "doc.on.doc") }
            }
            .accessibilityIdentifier("details.copy")
            Button { Task { await model.refreshAvatar() } } label: {
                Label { Text("Refresh picture", bundle: .module) } icon: { Image(systemName: "arrow.clockwise") }
            }
        }
        .tint(.primary)
    }

    // MARK: Room

    @ViewBuilder private func roomSection(_ room: RoomDetails) -> some View {
        Section {
            if !room.description.isEmpty {
                Text(verbatim: room.description).textSelection(.enabled)
            }
            editable(.subject, value: room.subject, enabled: room.canChangeSubject) {
                LabeledContent { Text(verbatim: room.subject) } label: { Text("Topic", bundle: .module) }
            }
            editable(.nick, value: room.nick, enabled: true) {
                LabeledContent { Text(verbatim: room.nick) } label: { Text("Your nickname", bundle: .module) }
            }
        }
    }

    @ViewBuilder private func editable(_ edit: Edit, value: String, enabled: Bool, @ViewBuilder label: () -> some View) -> some View {
        if enabled {
            Button {
                draft = value
                editing = edit
            } label: { label() }
            .tint(.primary)
        } else if !value.isEmpty {
            label()
        }
    }

    private var editTitle: Text {
        editing == .subject ? Text("Topic", bundle: .module) : Text("Your nickname in this group", bundle: .module)
    }
}

extension ChatDetailsView {
    // MARK: Contact

    @ViewBuilder private func contactSections(_ contact: ContactDetails) -> some View {
        if contact.inRoster {
            Section {
                TextField(text: $rosterName, prompt: Text(verbatim: contact.ownName ?? header.title)) { Text("Name", bundle: .module) }
                    .focused($editsName)
                    .onSubmit(saveName)
                    .onChange(of: editsName) { _, editing in if !editing { saveName() } }
                    .onDisappear(perform: saveName)
                    .submitLabel(.done)
            } header: {
                Text("Name", bundle: .module)
            } footer: {
                if let own = contact.ownName { Text("They call themselves \(own).", bundle: .module) }
            }
        }
        Section {
            if contact.asksUs {
                LabeledContent {
                    DecisionButtons(onAccept: { Task { await model.setSharing(true) } }, onDecline: { Task { await model.setSharing(false) } })
                } label: {
                    Text("Wants to see your status", bundle: .module)
                }
            }
            if model.canRequestSubscription {
                Button { Task { await model.requestSubscription() } } label: {
                    Text(contact.inRoster ? "Ask to see their status" : "Add to contacts", bundle: .module)
                }
            }
            if model.canCancelRequest {
                Button(role: .destructive) { Task { await model.cancelRequest() } } label: {
                    Text("Cancel my request", bundle: .module)
                }
            }
            if model.canStopSharing {
                Button(role: .destructive) { confirming = .stopSharing } label: {
                    Text("Stop sharing my status", bundle: .module)
                }
            }
            if model.canRevokeApproval {
                Button(role: .destructive) { Task { await model.setSharing(false) } } label: {
                    Text("Take back the approval", bundle: .module)
                }
            }
        } header: {
            Text("Status", bundle: .module)
        } footer: {
            if let sharing = model.sharing { sharingNote(sharing) }
        }
    }

    private func sharingNote(_ sharing: ChatDetailsModel.Sharing) -> Text {
        switch sharing {
        case .mutual: Text("You can each see the other's status.", bundle: .module)
        case .theyShare: Text("You see their status. They cannot see yours.", bundle: .module)
        case .weShare: Text("They see your status. You cannot see theirs.", bundle: .module)
        case .asked: Text("Waiting for them to approve your request.", bundle: .module)
        case .neither where model.canRevokeApproval: Text("Neither of you can see the other's status. They will see yours once they ask: you approved it ahead.", bundle: .module)
        case .neither: Text("Neither of you can see the other's status.", bundle: .module)
        }
    }

    private func saveName() {
        let name = rosterName
        Task { await model.rename(name) }
    }

    // MARK: Encryption

    private var encryption: some View {
        Section {
            Toggle(isOn: Binding(get: { header.encrypted }, set: { on in
                if on { Task { await model.setEncrypted(true) } } else { confirming = .encryptionOff }
            })) {
                Label { Text("Encrypted (OMEMO)", bundle: .module) } icon: { Image(systemName: "lock") }
            }
            if let onSecurity {
                Button(action: onSecurity) {
                    if header.keysToReview {
                        Label { Text("New keys to review", bundle: .module) } icon: { Image(systemName: "exclamationmark.shield").foregroundStyle(.warning) }
                    } else {
                        Label { Text("Encryption keys", bundle: .module) } icon: { Image(systemName: "key") }
                    }
                }
                .tint(.primary)
                .accessibilityIdentifier("details.security")
            }
        } footer: {
            if header.encrypted { Text("Messages can be read only on the devices you trust.", bundle: .module) }
        }
    }

    // MARK: Members

    @ViewBuilder private var members: some View {
        Section {
            if details.room?.canInvite == true, invitePicker != nil {
                Button { inviting = true } label: {
                    Label { Text("Invite", bundle: .module) } icon: { Image(systemName: "person.badge.plus") }
                }
            }
            if let link = URL(string: "xmpp:\(model.chat.jid)?join") {
                ShareLink(item: link) {
                    Label { Text("Share invitation link", bundle: .module) } icon: { Image(systemName: "link") }
                }
            }
        }
        // ponytail: a search only for a crowd; ten is a guess at where scrolling stops being enough.
        if model.members.count + (details.room?.absent.count ?? 0) > 10 {
            Section {
                TextField(text: Binding(get: { model.memberQuery }, set: { model.memberQuery = $0 }), prompt: Text("Search members", bundle: .module)) {
                    Text("Search members", bundle: .module)
                }
                .autocorrectionDisabled()
                .accessibilityIdentifier("details.members.search")
                if !model.memberQuery.isEmpty, model.memberGroups.isEmpty, model.absentMembers.isEmpty {
                    Text("No one matches", bundle: .module).foregroundStyle(.secondary)
                }
            }
        }
        ForEach(model.memberGroups) { group in
            Section {
                ForEach(group.members) { member in
                    Button { self.member = MemberTarget(member, actions: model.actions(for: member)) } label: {
                        PeerRow(
                            Text(verbatim: member.nick),
                            subtitle: member.jid.map { Text(verbatim: $0) },
                            avatar: Avatar(name: member.nick, jid: member.jid ?? "\(member.nick)@\(model.chat.jid)", account: model.chat.account, presence: member.presence)
                        ) {
                            if member.isMe { Text("You", bundle: .module).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .tint(.primary)
                }
            } header: {
                rankGroupTitle(group.rank)
            }
        }
        if !model.absentMembers.isEmpty {
            Section {
                ForEach(model.absentMembers) { person in
                    Button { member = MemberTarget(person) } label: {
                        PeerRow(
                            Text(verbatim: person.nick ?? person.jid),
                            subtitle: person.nick == nil ? nil : Text(verbatim: person.jid),
                            avatar: Avatar(name: person.nick ?? person.jid, jid: person.jid, account: model.chat.account)
                        ) {
                            rankText(person.rank)?.font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                }
            } header: {
                Text("Not in the group now", bundle: .module)
            }
        }
    }

    // MARK: Running the room

    @ViewBuilder private func running(_ room: RoomDetails) -> some View {
        if room.canConfigure || room.banned != nil || room.canDestroy {
            Section {
                if room.canConfigure {
                    Button { showsSettings = true } label: {
                        Label { Text("Group settings", bundle: .module) } icon: { Image(systemName: "slider.horizontal.3") }
                    }
                }
                if let banned = room.banned {
                    Button { showsBanned = true } label: {
                        LabeledContent {
                            Text(verbatim: "\(banned.count)")
                        } label: {
                            Label { Text("Banned", bundle: .module) } icon: { Image(systemName: "nosign") }
                        }
                    }
                }
                if room.canDestroy {
                    Button(role: .destructive) {
                        reason = ""
                        destroying = true
                    } label: {
                        Label { Text("Delete for everyone", bundle: .module) } icon: { Image(systemName: "trash") }
                    }
                }
            } header: {
                Text("Administration", bundle: .module)
            }
            .tint(.primary)
        }
    }

    // MARK: The ways out

    @ViewBuilder private var exits: some View {
        if let contact = details.contact {
            Section {
                if contact.blocked {
                    Button { Task { await model.setBlocked(false) } } label: { Text("Unblock", bundle: .module) }
                } else {
                    Button(role: .destructive) { confirming = .block } label: { Text("Block", bundle: .module) }
                }
                if contact.inRoster {
                    Button(role: .destructive) { confirming = .removeContact } label: { Text("Remove from contacts", bundle: .module) }
                }
            }
        } else if header.isRoom {
            Section {
                if header.lock != .notJoined {
                    Button(role: .destructive) { confirming = .leave } label: { Text("Leave group", bundle: .module) }
                }
                Button(role: .destructive) { confirming = .removeRoom } label: { Text("Delete group", bundle: .module) }
            } footer: {
                if model.isLastOwner { lastOwnerNote }
            }
        }
    }

    private var lastOwnerNote: Text {
        Text("You are the group's only owner: name another owner first, or nobody will be able to manage it.", bundle: .module)
    }

    /// The note over the invitation picker: what new members cannot read.
    private var inviteNote: Text? {
        header.encrypted ? Text("New members cannot read encrypted messages sent before they joined.", bundle: .module) : nil
    }

    /// The card of the person `focus` names, once, when the room has been read.
    private func openFocusedCard() {
        guard let focus, !focused, model.isLoaded, let occupant = model.members.first(where: { $0.nick == focus }) else { return }
        focused = true
        member = MemberTarget(occupant, actions: model.actions(for: occupant))
    }

    private var confirmTitle: Text {
        switch confirming {
        case .removeContact: Text("Remove \(header.title) from contacts?", bundle: .module)
        case .block: Text("Block \(header.title)?", bundle: .module)
        case .leave: Text("Leave \(header.title)?", bundle: .module)
        case .removeRoom: Text("Delete \(header.title)?", bundle: .module)
        case .stopSharing: Text("Stop sharing your status with \(header.title)?", bundle: .module)
        case .encryptionOff: Text("Turn encryption off?", bundle: .module)
        case nil: Text(verbatim: "")
        }
    }

    private func confirmAction(_ confirm: Confirm) -> Text {
        switch confirm {
        case .removeContact: Text("Remove", bundle: .module)
        case .block: Text("Block", bundle: .module)
        case .leave: Text("Leave", bundle: .module)
        case .removeRoom: Text("Delete", bundle: .module)
        case .stopSharing: Text("Stop Sharing", bundle: .module)
        case .encryptionOff: Text("Turn Off", bundle: .module)
        }
    }

    private func confirmMessage(_ confirm: Confirm) -> Text {
        switch confirm {
        case .removeContact: Text("You stop seeing each other's status. The chat stays.", bundle: .module)
        case .block: Text("They cannot write to you or see your status.", bundle: .module)
        case .leave where model.isLastOwner: lastOwnerNote
        case .leave: Text("You stop getting its messages and it leaves your list. Its history stays on this device; you can join again with Join Group in New Chat.", bundle: .module)
        case .removeRoom: Text("You leave the group, and its history goes from this device.", bundle: .module)
        case .stopSharing: Text("They will no longer see when you are online. They can ask again.", bundle: .module)
        case .encryptionOff: Text("New messages in this chat go out unencrypted.", bundle: .module)
        }
    }
}

#Preview("Contact") {
    NavigationStack {
        ChatDetailsView(model: ChatDetailsModel(chat: ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), client: .fixture(), header: Fixtures.aliceHeader), onCall: { _ in })
    }
}

#Preview("Group") {
    NavigationStack {
        ChatDetailsView(model: ChatDetailsModel(chat: ChatID(account: Fixtures.account, jid: "hiking.club@conference.example.org"), client: .fixture(), header: ChatHeader(title: "Hiking club", isRoom: true)))
    }
}
