import SwiftfulRouting
import SwiftUI

/// The member list (GROUPCHATS-SPEC.md §5.6): voice requests on top, then
/// owners, admins, moderators, participants, readers and the members who
/// are out; a search over nicks and JIDs; a tap opens the occupant card.
struct RoomMembersScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var query = ""
    @State private var selected: RoomPresentation.MemberRow?
    @State private var showsInvite = false
    @State private var inviteFailures: [String: String] = [:]

    var body: some View {
        let sections = RoomPresentation.memberSections(room.state, query: query)
        let total = sections.reduce(0) { $0 + $1.rows.count }
        List {
            if !room.state.voiceRequests.isEmpty, room.abilities.canAnswerVoiceRequests {
                Section(String(localized: "Rooms.voice.requests", defaultValue: "Asking to write")) {
                    ForEach(room.state.voiceRequests) { request in
                        HStack {
                            Text(request.nick)
                            Spacer()
                            Button(String(localized: "Rooms.voice.allow", defaultValue: "Allow")) {
                                Task { await room.answer(request, allow: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            Button(String(localized: "Rooms.voice.deny", defaultValue: "Deny"), role: .destructive) {
                                Task { await room.answer(request, allow: false) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            ForEach(sections, id: \.section) { group in
                Section(title(of: group.section) + " (\(group.rows.count))") {
                    ForEach(group.rows) { row in
                        Button {
                            selected = row
                        } label: {
                            MemberRowView(row: row, room: room)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .searchable(text: $query)
        .sharedTopBar(
            title: String(localized: "Rooms.members.title", defaultValue: "Members"),
            subtitle: query.isEmpty ? nil : String(localized: "Rooms.members.found", defaultValue: "\(total) found"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) {
                    router.dismissScreen()
                }
            },
            trailing: {
                if room.abilities.canInvite {
                    SharedTopBarButton(image: Image(systemName: "person.badge.plus")) {
                        showsInvite = true
                    }
                    .accessibilityLabel(String(localized: "Rooms.invite.action", defaultValue: "Invite"))
                }
            }
        )
        .task {
            await room.start()
            await room.loadMembers()
        }
        .onDisappear { room.stop() }
        .sheet(item: $selected) { row in
            OccupantSheet(room: room, nick: row.occupant != nil ? row.nick : "", memberJID: row.member?.jid, onMessage: { jid in
                selected = nil
                router.showScreen(.push) { _ in
                    ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: room.owner, peer: jid))
                }
            })
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsInvite) {
            ContactPickerSheet(
                owner: room.owner,
                title: String(localized: "Rooms.invite.action", defaultValue: "Invite"),
                excluded: Set(room.state.members?.map(\.jid) ?? [])
            ) { jids in
                Task { inviteFailures = await room.invite(jids) }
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

    private func title(of section: RoomPresentation.MemberSection) -> String {
        switch section {
        case .owners: return String(localized: "Rooms.section.owners", defaultValue: "Owners")
        case .admins: return String(localized: "Rooms.section.admins", defaultValue: "Admins")
        case .moderators: return String(localized: "Rooms.section.moderators", defaultValue: "Moderators")
        case .participants: return String(localized: "Rooms.section.participants", defaultValue: "Members")
        case .visitors: return String(localized: "Rooms.section.visitors", defaultValue: "Readers")
        case .offline: return String(localized: "Rooms.section.offline", defaultValue: "Not here")
        }
    }
}

/// One member row: presence dot, nick, "You", JID or status, rank.
private struct MemberRowView: View {
    let row: RoomPresentation.MemberRow
    @ObservedObject var room: RoomViewModel

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Text(row.displayName)
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(room.authors.color(forNick: row.nick) ?? SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    if row.isSelf {
                        Text(String(localized: "Rooms.members.you", defaultValue: "You"))
                            .font(SharedStyle.Fonts.sub1)
                            .padding(.horizontal, 6)
                            .background(SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Capsule())
                    }
                }
                let detail = row.jid.isEmpty ? row.status : row.jid
                if !detail.isEmpty {
                    Text(detail)
                        .font(SharedStyle.Fonts.body4)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let badge = RoomRankBadge.title(row.rank) {
                Text(badge)
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var dotColor: Color {
        guard row.occupant != nil else { return .clear }
        switch row.show {
        case "away", "xa": return SharedStyle.Colors.Status.orange
        case "dnd": return SharedStyle.Colors.Status.red
        default: return SharedStyle.Colors.Status.green
        }
    }
}

/// The occupant card (§5.6): write, their devices, and the actions the room
/// grants us on them (`OccupantAction`, from `Occupant.caps`); a kick, a ban
/// or a membership taken away is confirmed and may carry a reason.
struct OccupantSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var room: RoomViewModel
    /// The occupant's nick; `""` for a member who is out (then `memberJID` names them).
    let nick: String
    var memberJID: String?
    let onMessage: (BareJID) -> Void

    @State private var pending: OccupantAction?
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayName)
                            .font(SharedStyle.Fonts.head2semibold)
                        if let jid = targetJID {
                            Text(jid)
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                        if let badge = RoomRankBadge.title(rank) {
                            Text(badge)
                                .font(SharedStyle.Fonts.body4)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                        if let status = occupant?.status, !status.isEmpty {
                            Text(status)
                                .font(SharedStyle.Fonts.body3)
                        }
                    }
                }
                if let jid = targetJID.flatMap({ try? BareJID($0) }), jid != room.owner {
                    Section {
                        Button(String(localized: "Rooms.message.private", defaultValue: "Message privately"), systemImage: "bubble.left") {
                            onMessage(jid)
                        }
                    }
                }
                if !actions.isEmpty {
                    Section {
                        ForEach(actions, id: \.self) { action in
                            Button(title(of: action), role: action.isDestructive ? .destructive : nil) {
                                if action.isDestructive {
                                    pending = action
                                } else {
                                    Task { await perform(action, reason: nil) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: .globalOk)) { dismiss() }
                }
            }
            .alert(pending.map(title(of:)) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                TextField(String(localized: "Rooms.reason.placeholder", defaultValue: "Reason (optional)"), text: $reason)
                Button(.globalCancel, role: .cancel) { reason = "" }
                Button(pending.map(title(of:)) ?? "", role: .destructive) {
                    if let action = pending {
                        let given = reason
                        Task { await perform(action, reason: given) }
                    }
                    reason = ""
                }
            } message: {
                Text(pending.map(hint(of:)) ?? "")
            }
        }
    }

    private var occupant: TackyTypes.Occupant? {
        nick.isEmpty ? nil : room.state.occupants[nick]
    }

    private var member: TackyTypes.MucMember? {
        guard let memberJID else { return nil }
        return room.state.members?.first { $0.jid.lowercased() == memberJID.lowercased() }
    }

    private var displayName: String {
        if !nick.isEmpty { return nick }
        if let name = member?.nick, !name.isEmpty { return name }
        return memberJID ?? ""
    }

    private var targetJID: String? {
        if let jid = occupant?.jid, !jid.isEmpty {
            return String(jid.split(separator: "/", maxSplits: 1).first ?? Substring(jid)).lowercased()
        }
        return memberJID?.lowercased()
    }

    private var rank: RoomRank {
        if let occupant { return RoomRank(affiliation: occupant.affiliation ?? "", role: occupant.role ?? "") }
        return RoomRank(affiliation: member?.affiliation ?? "", role: "")
    }

    private var actions: [OccupantAction] {
        if let occupant { return OccupantAction.available(for: occupant, me: room.state.me) }
        if let member { return OccupantAction.available(forMember: member, me: room.state.me, myJID: room.owner.rawValue) }
        return []
    }

    private func perform(_ action: OccupantAction, reason: String?) async {
        await room.perform(action, nick: occupant?.nick ?? "", jid: targetJID ?? "", reason: reason)
        if room.lastError == nil, action == .kick || action == .ban {
            dismiss()
        }
    }

    private func title(of action: OccupantAction) -> String {
        switch action {
        case .kick: return String(localized: "Rooms.action.kick", defaultValue: "Remove from the group…")
        case .ban: return String(localized: "Rooms.action.ban", defaultValue: "Ban…")
        case .grantVoice: return String(localized: "Rooms.action.grantVoice", defaultValue: "Allow to write")
        case .revokeVoice: return String(localized: "Rooms.action.revokeVoice", defaultValue: "Make a reader")
        case .makeModerator: return String(localized: "Rooms.action.makeModerator", defaultValue: "Make moderator")
        case .revokeModerator: return String(localized: "Rooms.action.revokeModerator", defaultValue: "Remove moderator")
        case .grantMembership: return String(localized: "Rooms.action.grantMembership", defaultValue: "Make a member")
        case .revokeMembership: return String(localized: "Rooms.action.revokeMembership", defaultValue: "Remove membership…")
        case .makeAdmin: return String(localized: "Rooms.action.makeAdmin", defaultValue: "Make admin")
        case .makeOwner: return String(localized: "Rooms.action.makeOwner", defaultValue: "Make owner")
        case .removeAdmin: return String(localized: "Rooms.action.removeAdmin", defaultValue: "Remove admin")
        }
    }

    private func hint(of action: OccupantAction) -> String {
        switch action {
        case .kick: return String(localized: "Rooms.action.kick.hint", defaultValue: "A removal only lasts until they come back in.")
        case .ban: return String(localized: "Rooms.action.ban.hint", defaultValue: "A ban keeps them out until it is lifted.")
        case .revokeMembership: return String(localized: "Rooms.action.revokeMembership.hint", defaultValue: "In a members-only group they will be put out.")
        default: return ""
        }
    }
}

/// The ban list, for admins: lift a ban.
struct RoomBanListScreen: View {
    @Environment(\.router) private var router
    @ObservedObject var room: RoomViewModel

    var body: some View {
        List {
            if let list = room.state.outcasts {
                if list.isEmpty {
                    Text(String(localized: "Rooms.banned.none", defaultValue: "Nobody is banned."))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                ForEach(list) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.jid)
                            if !item.reason.isEmpty {
                                Text(item.reason)
                                    .font(SharedStyle.Fonts.body4)
                                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                            }
                        }
                        Spacer()
                        Button(String(localized: "Rooms.banned.lift", defaultValue: "Lift")) {
                            Task { await room.unban(item.jid) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .sharedTopBar(
            title: String(localized: "Rooms.banned", defaultValue: "Banned"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) { router.dismissScreen() }
            }
        )
        // Listening while up: a Lift is shown by its AffiliationChanged, and
        // Group info under this screen has stopped listening on leaving.
        .task {
            await room.start()
            await room.loadOutcasts()
        }
        .onDisappear { room.stop() }
    }
}

/// Who follows the room on MUC/Sub (ejabberd), for admins.
struct RoomSubscribersScreen: View {
    @Environment(\.router) private var router
    @ObservedObject var room: RoomViewModel

    var body: some View {
        List {
            if let subscribers = room.subscribers {
                ForEach(subscribers, id: \.jid) { subscriber in
                    VStack(alignment: .leading) {
                        Text(subscriber.nick.isEmpty ? subscriber.jid : subscriber.nick)
                        Text(subscriber.jid)
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .sharedTopBar(
            title: String(localized: "Rooms.subscribers", defaultValue: "Subscribers"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) { router.dismissScreen() }
            }
        )
        .task { await room.loadSubscribers() }
    }
}
