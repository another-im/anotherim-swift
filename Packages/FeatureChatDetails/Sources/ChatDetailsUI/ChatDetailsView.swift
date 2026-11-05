import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ChatDetailsCore
import SwiftUI

/// A chat's details: an inspector beside the chat on the Mac and a wide
/// iPad, a page pushed after it on a phone. As the messengers have it: the
/// contact or the room at the top with a row of tiles (calls, mute, search,
/// invite), then what they say of themselves, the media, encryption, the
/// room's people (each a card of what we may do to them), its running for
/// those who may, our part in a contact's status, and the ways out last. The
/// technical (copy the address, fetch the picture again) is in the toolbar's
/// menu, renaming behind Edit. What belongs to another feature is the
/// shell's: a call, the chat's search, the keys to review, the invitation
/// picker, the media, a chat with someone. `focus`, a nick, opens that
/// person's card once the room is read (a sender tapped in the chat).
public struct ChatDetailsView: View {
    /// The invitation picker: who is in the room already (bare addresses, not
    /// to be offered), a note to show over the list, and where the chosen go.
    public typealias InvitePicker = (_ members: [String], _ note: Text?, _ onDone: @escaping ([String]) -> Void) -> AnyView

    @State private var running: BotCommand?
    @State private var model: ChatDetailsModel
    /// Call someone (the contact, or a room's member), by address; video or not.
    let onCall: ((_ jid: String, _ video: Bool) -> Void)?
    /// The chat's own search, which lives with the chat.
    let onSearch: (() -> Void)?
    let onSecurity: (() -> Void)?
    let invitePicker: InvitePicker?
    /// The chat's media (the shell's, from the media feature), under the top.
    let media: AnyView?
    /// Open the chat with someone (a room's member, by address).
    let onMessage: ((String) -> Void)?
    let onGone: () -> Void
    let focus: String?

    @State private var focused = false
    @State private var renaming = false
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
        model: ChatDetailsModel, onCall: ((_ jid: String, _ video: Bool) -> Void)? = nil, onSearch: (() -> Void)? = nil,
        onSecurity: (() -> Void)? = nil, invitePicker: InvitePicker? = nil, media: AnyView? = nil,
        onMessage: ((String) -> Void)? = nil, onGone: @escaping () -> Void = {}, focus: String? = nil
    ) {
        _model = State(initialValue: model)
        (self.onCall, self.onSearch, self.onSecurity, self.invitePicker, self.media) = (onCall, onSearch, onSecurity, invitePicker, media)
        (self.onMessage, self.onGone, self.focus) = (onMessage, onGone, focus)
    }

    private var header: ChatHeader { model.header }
    private var details: ChatDetails { model.details }

    public var body: some View {
        Form {
            top
            about
            if let media { media }
            if !header.isSelf { encryption }
            if header.canSetEphemeral || header.ephemeral > 0 { disappearing }
            if !model.commands.isEmpty { commandsSection }
            if header.isRoom { members }
            if let room = details.room { running(room) }
            if let contact = details.contact { status(contact) }
            account
            exits
        }
        .formStyle(.grouped)
        .navigationTitle(header.isRoom ? Text("Group info", bundle: .module) : Text("Info", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .task { await model.follow() }
        .task { await model.loadCommands() }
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
            if confirm == .block {
                Button(role: .destructive) { Task { await model.reportSpam() } } label: { Text("Report Spam and Block", bundle: .module) }
            }
        } message: { confirm in
            confirmMessage(confirm)
        }
        .sheet(isPresented: $inviting) {
            invitePicker?(model.memberJIDs, inviteNote) { jids in Task { await model.invite(jids) } }
        }
        .sheet(item: $member) { target in
            MemberCard(target: target, model: model, onMessage: onMessage, onCall: onCall)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $renaming) { RenameSheet(model: model) }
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
                    presenceLine?.font(.subheadline).foregroundStyle(.secondary)
                } else {
                    PeerHeader(Text(verbatim: header.title), subtitle: presenceLine, avatar: avatar, size: .large)
                }
                if !header.isSelf {
                    Text(verbatim: model.chat.jid).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .textSelection(.enabled)
            if !header.isSelf || onSearch != nil { tiles }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// The row of equal tiles under the name: what one does with a chat
    /// most, as the messengers put it there. A room's call is audio, as its
    /// header's.
    private var tiles: some View {
        HStack(spacing: Space.small) {
            // A contact's calls stay in the row while they cannot be made
            // (offline, no device that takes calls), dimmed, so the row keeps
            // its shape.
            if let onCall, model.canBeCalled {
                Group {
                    ActionButton(Text("Audio", bundle: .module), systemImage: "phone") { onCall(model.chat.jid, false) }
                        .accessibilityIdentifier("details.audio")
                    ActionButton(Text("Video", bundle: .module), systemImage: "video") { onCall(model.chat.jid, true) }
                        .accessibilityIdentifier("details.video")
                }
                .disabled(!model.canCall)
            }
            if model.canGroupCall {
                ActionButton(header.roomCall == nil ? Text("Call", bundle: .module) : Text("Join", bundle: .module), systemImage: "phone") {
                    Task { await model.groupCall(video: false) }
                }
                .accessibilityIdentifier("details.groupcall")
            }
            if !header.isSelf {
                ActionMenu(muteTitle, systemImage: muteSymbol) {
                    MuteMenu(
                        isMuted: details.mute != nil, level: details.notify, inline: true,
                        onMute: { duration in Task { await model.mute(duration) } },
                        onNotify: { level in Task { await model.setNotify(level) } }
                    )
                }
                .accessibilityIdentifier("details.mute")
            }
            if let onSearch {
                ActionButton(Text("Search", bundle: .module), systemImage: "magnifyingglass", action: onSearch)
                    .accessibilityIdentifier("details.search")
            }
            if details.room?.canInvite == true, invitePicker != nil {
                ActionButton(Text("Invite", bundle: .module), systemImage: "person.badge.plus") { inviting = true }
                    .accessibilityIdentifier("details.invite")
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if details.contact?.inRoster == true {
            ToolbarItem(placement: .primaryAction) {
                Button { renaming = true } label: { Text("Edit", bundle: .module) }
                    .accessibilityIdentifier("details.edit")
            }
        }
        if !header.isSelf {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { PlatformPasteboard.copy(model.chat.jid) } label: {
                        Label { Text("Copy address", bundle: .module) } icon: { Image(systemName: "doc.on.doc") }
                    }
                    .accessibilityIdentifier("details.copy")
                    Button { Task { await model.refreshAvatar() } } label: {
                        Label { Text("Refresh picture", bundle: .module) } icon: { Image(systemName: "arrow.clockwise") }
                    }
                    .accessibilityIdentifier("details.refresh")
                } label: {
                    Label { Text("More", bundle: .module) } icon: { Image(systemName: moreSymbol) }
                }
                .accessibilityIdentifier("details.more")
            }
        }
    }

    /// The glass circle draws its own ring on 26; before, the symbol has it.
    private var moreSymbol: String {
        if #available(iOS 26, macOS 26, *) { return "ellipsis" }
        return "ellipsis.circle"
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

    private var presenceLine: Text? {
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

    /// What they say of themselves: a contact's status message, a room's
    /// description, topic and our nickname there.
    @ViewBuilder private var about: some View {
        if let words = details.contact?.status, !words.isEmpty {
            Section { Text(verbatim: words).textSelection(.enabled) }
        }
        if let room = details.room { roomSection(room) }
    }

    /// Which of our accounts the chat is on, when there is more than one.
    @ViewBuilder private var account: some View {
        if details.otherAccounts {
            Section {
                LabeledContent { Text(verbatim: model.chat.account) } label: { Text("Account", bundle: .module) }
            }
        }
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
            .accessibilityIdentifier(edit == .subject ? "details.topic" : "details.nick")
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

    /// Who sees whose status, and what we may ask or take back.
    private func status(_ contact: ContactDetails) -> some View {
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

    // MARK: Encryption

    /// What they offer to run (XEP-0050): a bot's commands, a gateway's settings.
    private var commandsSection: some View {
        Section {
            ForEach(model.commands) { command in
                Button { running = command } label: { Text(verbatim: command.name) }
                    .tint(.primary)
            }
        } header: {
            Text("Commands", bundle: .module)
        }
        .sheet(item: $running) { command in CommandSheet(model: model, command: command) }
    }

    /// The chat's timer (XEP-0466): our messages, and theirs once read, end
    /// when it is up. In a room only a moderator sets it; anyone else sees it.
    private var disappearing: some View {
        Section {
            Picker(selection: Binding(get: { header.ephemeral }, set: { seconds in Task { await model.setEphemeral(seconds) } })) {
                ForEach(Array(Set(ChatHeader.ephemeralChoices + [header.ephemeral])).sorted(), id: \.self) { seconds in
                    ephemeralWord(seconds).tag(seconds)
                }
            } label: {
                Label { Text("Disappearing Messages", bundle: .module) } icon: { Image(systemName: "timer") }
            }
            .disabled(!header.canSetEphemeral)
            .accessibilityIdentifier("details.ephemeral")
        } footer: {
            Text("New messages here disappear for everyone once the time is up after they are read.", bundle: .module)
        }
    }

    private var encryption: some View {
        Section {
            Toggle(isOn: Binding(get: { header.encrypted }, set: { on in
                if on { Task { await model.setEncrypted(true) } } else { confirming = .encryptionOff }
            })) {
                Label { Text("Encrypted (OMEMO)", bundle: .module) } icon: { Image(systemName: "lock") }
            }
            .accessibilityIdentifier("details.encrypted")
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
                    .accessibilityIdentifier("details.member.\(member.nick)")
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
                    .accessibilityIdentifier("details.absent.\(person.jid)")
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
                    .accessibilityIdentifier("details.roomSettings")
                }
                if let banned = room.banned {
                    Button { showsBanned = true } label: {
                        LabeledContent {
                            Text(verbatim: "\(banned.count)")
                        } label: {
                            Label { Text("Banned", bundle: .module) } icon: { Image(systemName: "nosign") }
                        }
                    }
                    .accessibilityIdentifier("details.banned")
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
                        .accessibilityIdentifier("details.unblock")
                } else {
                    Button(role: .destructive) { confirming = .block } label: { Text("Block", bundle: .module) }
                        .accessibilityIdentifier("details.block")
                }
                if contact.inRoster {
                    Button(role: .destructive) { confirming = .removeContact } label: { Text("Remove from contacts", bundle: .module) }
                        .accessibilityIdentifier("details.removeContact")
                }
            }
        } else if header.isRoom {
            Section {
                if header.lock != .notJoined {
                    Button(role: .destructive) { confirming = .leave } label: { Text("Leave group", bundle: .module) }
                        .accessibilityIdentifier("details.leave")
                }
                Button(role: .destructive) { confirming = .removeRoom } label: { Text("Delete group", bundle: .module) }
                    .accessibilityIdentifier("details.deleteRoom")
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
        case .removeContact: Text("You stop seeing each other's status, and your chat with them is deleted from this device.", bundle: .module)
        case .block: Text("They cannot write to you or see your status.", bundle: .module)
        case .leave where model.isLastOwner: lastOwnerNote
        case .leave: Text("You stop getting its messages and it leaves your list. Its history stays on this device; you can join again with Join Group in New Chat.", bundle: .module)
        case .removeRoom: Text("You leave the group, and its history goes from this device.", bundle: .module)
        case .stopSharing: Text("They will no longer see when you are online. They can ask again.", bundle: .module)
        case .encryptionOff: Text("New messages in this chat go out unencrypted.", bundle: .module)
        }
    }
}

/// The roster's name for a contact, behind Edit: Save or Return keeps it,
/// Cancel leaves it as it was.
struct RenameSheet: View {
    let model: ChatDetailsModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var contact: ContactDetails? { model.details.contact }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: $name, prompt: Text(verbatim: contact?.ownName ?? model.header.title)) { Text("Name", bundle: .module) }
                        .focused($focused)
                        .onSubmit(save)
                        .submitLabel(.done)
                        .accessibilityIdentifier("details.name")
                } footer: {
                    if let own = contact?.ownName { Text("They call themselves \(own).", bundle: .module) }
                }
            }
            .formStyle(.grouped)
            .disabled(model.isWorking)
            .navigationTitle(Text("Edit Contact", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton(Text("Save", bundle: .module), action: save)
                        .accessibilityIdentifier("details.name.save")
                }
            }
            .onAppear {
                name = contact?.rosterName ?? ""
                focused = true
            }
            .modifier(ErrorAlert(model: model))
        }
        .presentationDetents([.medium])
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 200)
        #endif
    }

    private func save() {
        let name = name
        Task {
            await model.rename(name)
            if model.error == nil { dismiss() }
        }
    }
}

#Preview("Contact") {
    NavigationStack {
        ChatDetailsView(
            model: ChatDetailsModel(chat: ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), client: .fixture(), header: Fixtures.aliceHeader),
            onCall: { _, _ in }, onSearch: {}
        )
    }
}

#Preview("Contact, dark") {
    NavigationStack {
        ChatDetailsView(
            model: ChatDetailsModel(chat: ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), client: .fixture(), header: Fixtures.aliceHeader),
            onCall: { _, _ in }, onSearch: {}
        )
    }
    .preferredColorScheme(.dark)
}

#Preview("Group") {
    NavigationStack {
        ChatDetailsView(
            model: ChatDetailsModel(chat: ChatID(account: Fixtures.account, jid: "hiking.club@conference.example.org"), client: .fixture(), header: ChatHeader(title: "Hiking club", isRoom: true)),
            onCall: { _, _ in }, onSearch: {}, invitePicker: { _, _, _ in AnyView(EmptyView()) }
        )
    }
    .preferredColorScheme(.dark)
}

/// "Off", or the timer's length in the user's words ("1 day").
func ephemeralWord(_ seconds: Int) -> Text {
    seconds == 0 ? Text("Off", bundle: .module) : Text(verbatim: Duration.seconds(seconds).formatted(.units(allowed: [.weeks, .days, .hours, .minutes], width: .wide, maximumUnitCount: 1)))
}

/// One command run to its end, stage by stage: the service's form and notes,
/// its moves (Back, Next, Done); closing it cancels a session still open.
private struct CommandSheet: View {
    let model: ChatDetailsModel
    let command: BotCommand
    @State private var stage: CommandStage?
    @State private var answers: [String: [String]] = [:]
    @State private var problem: String?
    @State private var isWorking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let stage {
                    ForEach(Array(stage.notes.enumerated()), id: \.offset) { _, note in Text(verbatim: note) }
                    if let form = stage.form {
                        if !form.instructions.isEmpty { Text(verbatim: form.instructions).foregroundStyle(.secondary) }
                        Section { DataFormView(fields: form.fields, answers: $answers) }
                    }
                } else if problem == nil {
                    ProgressView()
                }
                if let problem { Text(verbatim: problem).foregroundStyle(.negative) }
            }
            .formStyle(.grouped)
            .disabled(isWorking)
            .navigationTitle(Text(verbatim: command.name))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Close", bundle: .module)) { close() }
                }
                if let stage, !stage.done {
                    if stage.actions.contains("prev") {
                        ToolbarItem(placement: .secondaryAction) { Button { move("prev") } label: { Text("Back", bundle: .module) } }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if stage.actions.contains("complete") || stage.actions.isEmpty {
                            Button { move(stage.actions.isEmpty ? nil : "complete") } label: { Text("Done", bundle: .module) }
                        } else {
                            Button { move("next") } label: { Text("Next", bundle: .module) }
                        }
                    }
                }
            }
            .task { await run(nil) }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private func move(_ action: String?) {
        Task { await run(action) }
    }

    private func run(_ action: String?) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let next = try await model.client.runCommand(model.chat, command.node, stage, action, answers)
            answers = Dictionary((next.form?.fields ?? []).map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
            stage = next
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func close() {
        if let stage, !stage.done, !stage.session.isEmpty {
            let (client, chat, node) = (model.client, model.chat, command.node)
            Task { _ = try? await client.runCommand(chat, node, stage, "cancel", [:]) }
        }
        dismiss()
    }
}
