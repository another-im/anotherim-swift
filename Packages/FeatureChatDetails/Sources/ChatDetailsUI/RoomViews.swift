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

/// One of a room's people: who, a chat with them, and what we may do to them;
/// a removal or ban asks first and takes a reason.
struct MemberCard: View {
    let target: MemberTarget
    let model: ChatDetailsModel
    let onMessage: ((String) -> Void)?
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
                }
                .listRowBackground(Color.clear)
                if let jid = target.jid, !target.isMe, let onMessage {
                    Section {
                        Button {
                            dismiss()
                            onMessage(jid)
                        } label: {
                            Label { Text("Message", bundle: .module) } icon: { Image(systemName: "message") }
                        }
                    }
                }
                let plain = target.actions.filter { !$0.isDestructive }
                if !plain.isEmpty {
                    Section {
                        ForEach(plain, id: \.self) { action in
                            Button { run(action) } label: { title(action) }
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
                    Button { dismiss() } label: { Text("Done", bundle: .module) }
                }
            }
            .alert(confirming.map(title) ?? Text(verbatim: ""), isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { action in
                TextField(text: $reason) { Text("Reason (optional)", bundle: .module) }
                Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
                Button(role: .destructive) { run(action) } label: { title(action) }
            } message: { _ in
                Text(verbatim: target.name)
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
        #endif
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

/// The room's settings form as the server gives it; Save sends what changed.
struct RoomSettingsSheet: View {
    let model: ChatDetailsModel
    @Environment(\.dismiss) private var dismiss
    @State private var form: DataForm?
    @State private var answers: [String: [String]] = [:]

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
                    Button { dismiss() } label: { Text("Cancel", bundle: .module) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { if await model.saveRoomForm(answers) { dismiss() } }
                    } label: { Text("Save", bundle: .module) }
                    .disabled(form == nil || model.isWorking)
                }
            }
            .task {
                guard form == nil else { return }
                guard let loaded = await model.roomForm() else { return dismiss() }
                answers = Dictionary(loaded.fields.map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
                form = loaded
            }
            .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
            } message: {
                Text(verbatim: model.error ?? "")
            }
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
                    Button { dismiss() } label: { Text("Done", bundle: .module) }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 360)
        #endif
    }
}
