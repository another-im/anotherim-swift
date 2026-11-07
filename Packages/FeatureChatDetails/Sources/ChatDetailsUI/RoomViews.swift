import AnotherComponents
import AnotherDesign
import AnotherModels
import ChatDetailsCore
import SwiftUI

/// A rank as a member list's badge; nothing for the ordinary.
func rankText(_ rank: Occupant.Rank) -> Text? {
    switch rank {
    case .owner: Text("Owner", bundle: .module)
    case .admin: Text("Admin", bundle: .module)
    case .moderator: Text("Moderator", bundle: .module)
    case .reader: Text("Reader", bundle: .module)
    case .member, .none: nil
    }
}

/// A rank as the heading of the member list's group of it.
func rankGroupTitle(_ rank: Occupant.Rank) -> Text {
    switch rank {
    case .owner: Text("Owners", bundle: .module)
    case .admin: Text("Admins", bundle: .module)
    case .moderator: Text("Moderators", bundle: .module)
    case .reader: Text("Readers", bundle: .module)
    case .member, .none: Text("Members", bundle: .module)
    }
}

/// The "Not done" alert over a sheet, where the page's own cannot be seen.
struct ErrorAlert: ViewModifier {
    let model: ChatDetailsModel

    func body(content: Content) -> some View {
        content.alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }
}

/// Someone a member card is about: present (by nick) or on the member list only.
struct MemberTarget: Identifiable {
    var id: String
    var nick: String
    var jid: String?
    var rank: Occupant.Rank
    var presence: Presence?
    var isMe: Bool
    var actions: [MemberAction]

    init(_ occupant: Occupant, actions: [MemberAction]) {
        (id, nick, jid, rank, presence, isMe, self.actions) = ("nick:" + occupant.nick, occupant.nick, occupant.jid, occupant.rank, occupant.presence, occupant.isMe, actions)
    }

    init(_ member: AbsentMember) {
        (id, nick, jid, rank, presence, isMe, actions) = ("jid:" + member.jid, member.nick ?? "", member.jid, member.rank, nil, false, member.actions)
    }

    var name: String { nick.isEmpty ? (jid ?? "") : nick }
}

/// One of a room's people: who, a row of tiles (a chat with them, a call),
/// and what we may do to them; a removal or ban asks first and takes a
/// reason, handing over the room asks first.
struct MemberCard: View {
    let target: MemberTarget
    let model: ChatDetailsModel
    let onMessage: ((String) -> Void)?
    let onCall: ((_ jid: String, _ video: Bool) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var confirming: MemberAction?
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: Space.small) {
                        PeerHeader(
                            Text(verbatim: target.name), subtitle: target.jid.map { Text(verbatim: $0) },
                            avatar: Avatar(name: target.name, jid: target.jid ?? "\(target.nick)@\(model.chat.jid)", account: model.chat.account, presence: target.presence),
                            size: .large
                        )
                        if let rank = rankText(target.rank) { Tag(rank) }
                    }
                    .frame(maxWidth: .infinity)
                    if let jid = target.jid, !target.isMe, onMessage != nil || onCall != nil {
                        tiles(jid)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                let plain = target.actions.filter { !$0.isDestructive }
                if !plain.isEmpty {
                    Section {
                        ForEach(plain, id: \.self) { action in
                            Button {
                                if action.asksFirst { confirming = action } else { run(action) }
                            } label: { title(action) }
                            .accessibilityIdentifier("details.action.\(action)")
                        }
                    } header: {
                        Text("Role", bundle: .module)
                    }
                }
                let harsh = target.actions.filter(\.isDestructive)
                if !harsh.isEmpty {
                    Section {
                        ForEach(harsh, id: \.self) { action in
                            Button(role: .destructive) {
                                reason = ""
                                confirming = action
                            } label: { title(action) }
                            .accessibilityIdentifier("details.action.\(action)")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(model.isWorking)
            .navigationTitle(Text(verbatim: target.name))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    CloseButton(fallback: Text("Done", bundle: .module)) { dismiss() }
                }
            }
            .alert(confirming.map(title) ?? Text(verbatim: ""), isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { action in
                if action.isDestructive {
                    TextField(text: $reason) { Text("Reason (optional)", bundle: .module) }
                }
                Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
                Button(role: action.isDestructive ? .destructive : nil) { run(action) } label: { title(action) }
            } message: { action in
                switch action {
                case .makeOwner: Text("\(target.name) will be able to do everything you can, and you cannot take it back.", bundle: .module)
                case .makeAdmin: Text("\(target.name) will be able to manage the group's members and settings.", bundle: .module)
                default: Text(verbatim: target.name)
                }
            }
            .modifier(ErrorAlert(model: model))
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
        #endif
    }

    /// Known by address only in a room that shows addresses to us.
    private func tiles(_ jid: String) -> some View {
        HStack(spacing: Space.small) {
            if let onMessage {
                ActionButton(Text("Message", bundle: .module), systemImage: "message") {
                    dismiss()
                    onMessage(jid)
                }
                .accessibilityIdentifier("details.member.message")
            }
            if let onCall {
                ActionButton(Text("Audio", bundle: .module), systemImage: "phone") {
                    dismiss()
                    onCall(jid, false)
                }
                .accessibilityIdentifier("details.member.audio")
                ActionButton(Text("Video", bundle: .module), systemImage: "video") {
                    dismiss()
                    onCall(jid, true)
                }
                .accessibilityIdentifier("details.member.video")
            }
        }
    }

    private func run(_ action: MemberAction) {
        let reason = reason
        Task {
            await model.perform(action, nick: target.nick, jid: target.jid, reason: reason)
            if model.error == nil { dismiss() }
        }
    }

    private func title(_ action: MemberAction) -> Text {
        switch action {
        case .grantVoice: Text("Allow to write", bundle: .module)
        case .revokeVoice: Text("Make a reader", bundle: .module)
        case .makeModerator: Text("Make moderator", bundle: .module)
        case .revokeModerator: Text("Remove as moderator", bundle: .module)
        case .grantMembership: Text("Make a member", bundle: .module)
        case .revokeMembership: Text("Remove membership", bundle: .module)
        case .makeAdmin: Text("Make admin", bundle: .module)
        case .removeAdmin: Text("Remove as admin", bundle: .module)
        case .makeOwner: Text("Make owner", bundle: .module)
        case .kick: Text("Remove from the group", bundle: .module)
        case .ban: Text("Ban", bundle: .module)
        }
    }
}

/// The room's settings form as the server gives it; Save sends what changed,
/// and changes are not dropped without asking.
struct RoomSettingsSheet: View {
    let model: ChatDetailsModel
    @Environment(\.dismiss) private var dismiss
    @State private var form: DataForm?
    @State private var answers: [String: [String]] = [:]
    @State private var original: [String: [String]] = [:]
    @State private var discarding = false

    private var isChanged: Bool { form != nil && answers != original }

    var body: some View {
        NavigationStack {
            Group {
                if let form {
                    Form {
                        if !form.instructions.isEmpty {
                            Text(verbatim: form.instructions).font(.footnote).foregroundStyle(.secondary)
                        }
                        DataFormView(fields: form.fields, answers: $answers)
                    }
                    .formStyle(.grouped)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(Text("Group settings", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) {
                        if isChanged { discarding = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("details.roomSettings.cancel")
                    .confirmationDialog(Text("Discard changes?", bundle: .module), isPresented: $discarding, titleVisibility: .visible) {
                        Button(role: .destructive) { dismiss() } label: { Text("Discard Changes", bundle: .module) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton(Text("Save", bundle: .module)) {
                        Task { if await model.saveRoomForm(answers) { dismiss() } }
                    }
                    .disabled(!isChanged || model.isWorking)
                    .accessibilityIdentifier("details.roomSettings.save")
                }
            }
            .interactiveDismissDisabled(isChanged)
            .task {
                guard form == nil else { return }
                guard let loaded = await model.roomForm() else { return dismiss() }
                answers = Dictionary(loaded.fields.map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
                original = answers
                form = loaded
            }
            .modifier(ErrorAlert(model: model))
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }
}

/// Who may not come back into the room, each with Unban.
struct BannedSheet: View {
    let model: ChatDetailsModel
    @Environment(\.dismiss) private var dismiss

    private var banned: [String] { model.details.room?.banned ?? [] }

    var body: some View {
        NavigationStack {
            Group {
                if banned.isEmpty {
                    ContentUnavailableView { Label { Text("No one is banned", bundle: .module) } icon: { Image(systemName: "nosign") } }
                } else {
                    List(banned, id: \.self) { jid in
                        LabeledContent {
                            Button { Task { await model.unban(jid) } } label: { Text("Unban", bundle: .module) }
                                .accessibilityIdentifier("details.unban.\(jid)")
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        } label: {
                            Text(verbatim: jid)
                        }
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(Text("Banned", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    CloseButton(fallback: Text("Done", bundle: .module)) { dismiss() }
                }
            }
            .modifier(ErrorAlert(model: model))
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 360)
        #endif
    }
}
