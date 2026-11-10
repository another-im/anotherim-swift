import SwiftfulRouting
import SwiftUI
import UIKit

/// The member list (GROUPCHATS-SPEC.md §5.6), laid out after anotherim-js
/// muc-details.ts's people page: a slim field to find someone under the
/// title, Invite… first, voice requests, then owners, admins, moderators,
/// participants and visitors with their counts, the members who are out,
/// and the people this account blocks under Ignored, dimmed. A row is the
/// picture with its presence dot, the nick in its colour with "(you)" and
/// the rank's mark, and the real JID under it; a tap opens the member's
/// card, the "…" (or a long press) their menu.
struct RoomMembersScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    /// The nicks' colours and letters: the rows are drawn from values.
    @ObservedObject private var authors: RoomAuthorsModel
    /// "@nick" into the chat's field; `nil` where the page was not opened from the chat.
    var onMention: ((String) -> Void)?

    @StateObject private var blocking: BlockingStore
    @State private var query = ""
    @State private var selected: RoomPresentation.MemberRow?
    /// What the card asked for, done once it is down: a chat shown in the
    /// wide window's pane replaces the stack the card stands on, and doing
    /// it while the card went wedged the presentation.
    @State private var afterCard: AfterCard?
    @State private var pending: PendingOccupantAction?
    @State private var showsInvite = false
    @State private var inviteFailures: [String: String] = [:]

    init(room: RoomViewModel, env: AppEnvironment, onMention: ((String) -> Void)? = nil) {
        self.room = room
        _authors = ObservedObject(wrappedValue: room.authors)
        self.onMention = onMention
        _blocking = StateObject(wrappedValue: BlockingStore(appEnv: env))
    }

    var body: some View {
        let blocked = Set(blocking.blocked(account: room.owner).map { $0.rawValue.lowercased() })
        let sections = room.memberSections(query: query, blocked: blocked)
        let everyone = room.memberSections(blocked: blocked)
        let total = everyone.reduce(0) { $0 + ($1.section == .ignored ? 0 : $1.rows.count) }
        let shown = sections.reduce(0) { $0 + $1.rows.count }
        List {
            if room.abilities.canInvite, query.isEmpty {
                Section {
                    Button {
                        showsInvite = true
                    } label: {
                        Label(String(localized: "Rooms.people.invite", defaultValue: "Invite…"), systemImage: "person.badge.plus")
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                }
            }
            if !room.state.voiceRequests.isEmpty, room.abilities.canAnswerVoiceRequests {
                voiceRequestsSection
            }
            ForEach(sections, id: \.section) { group in
                Section {
                    ForEach(group.rows) { row in
                        memberRow(row, isIgnored: group.section == .ignored)
                    }
                } header: {
                    RoomPeopleSectionHeader(section: group.section, count: group.rows.count)
                }
            }
            if sections.isEmpty {
                Text(RoomPeople.emptyText(room.state, filtering: !query.isEmpty))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .background(SharedStyle.Colors.Background.light)
        .scrollDismissesKeyboard(.immediately)
        .sharedTopBar(
            title: String(localized: "Rooms.members.title", defaultValue: "Members"),
            subtitle: total > 0 ? total.formatted() : nil,
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) {
                    router.dismissScreen()
                }
            },
            expandable: { _ in
                RoomPeopleFindField(text: $query, count: query.isEmpty ? nil : RoomPeople.filterCount(shown: shown, total: total))
            }
        )
        .task {
            await room.start()
            await room.loadMembers()
        }
        .task {
            await blocking.load(account: room.owner)
        }
        .onDisappear { room.stop() }
        .sheet(item: $selected, onDismiss: cardDismissed) { row in
            OccupantSheet(
                room: room,
                nick: row.occupant != nil ? row.nick : "",
                memberJID: row.member?.jid,
                onMessage: { jid in
                    afterCard = .message(jid)
                    selected = nil
                },
                onMention: onMention.map { _ in
                    { nick in
                        afterCard = .mention(nick)
                        selected = nil
                    }
                }
            )
        }
        .sheet(isPresented: $showsInvite) {
            ContactPickerSheet(
                owner: room.owner,
                title: String(localized: "Rooms.invite.action", defaultValue: "Invite"),
                excluded: Set(room.state.members?.map(\.jid) ?? [])
            ) { jids in
                Task {
                    let failed = await room.invite(jids)
                    inviteFailures = failed
                    if failed.isEmpty {
                        router.showStatusToast(.normal(iconName: "person.badge.plus", title: String(localized: "Rooms.invite.sent", defaultValue: "Invitations sent.")))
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
        .occupantActionConfirmation($pending, room: room)
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }

    private var voiceRequestsSection: some View {
        Section(String(localized: "Rooms.voice.requests", defaultValue: "Asking to write")) {
            ForEach(room.state.voiceRequests) { request in
                HStack {
                    Text(request.nick)
                        .font(SharedStyle.Fonts.body2semibold)
                        .lineLimit(1)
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

    private func memberRow(_ row: RoomPresentation.MemberRow, isIgnored: Bool) -> some View {
        RoomMemberListRow(
            member: RoomMemberRowView(row: row, room: room, avatars: env.avatars, isIgnored: isIgnored),
            items: RoomPeople.menu(for: row, in: room.state, canMention: onMention != nil),
            onOpen: { selected = row },
            onSelect: { select($0, on: row) }
        )
        .equatable()
        .listRowInsets(EdgeInsets(top: SharedStyle.Spacing.medium, leading: SharedStyle.Padding.default, bottom: SharedStyle.Spacing.medium, trailing: SharedStyle.Padding.small))
    }

    /// The card is down: what it asked for now.
    private func cardDismissed() {
        guard let next = afterCard else { return }
        afterCard = nil
        switch next {
        case .message(let jid):
            openChat(jid)

        case .mention(let nick):
            onMention?(nick)
            router.dismissScreen()
        }
    }

    private func select(_ item: RoomPeople.Item, on row: RoomPresentation.MemberRow) {
        switch item {
        case .message(let jid):
            if let peer = try? BareJID(jid) { openChat(peer) }

        case .mention(let nick):
            onMention?(nick)
            router.dismissScreen()

        case .action(let action):
            let nick = row.occupant?.nick ?? ""
            if action.isDestructive {
                pending = PendingOccupantAction(action: action, nick: nick, jid: row.jid, name: row.displayName)
            } else {
                Task { await room.perform(action, nick: nick, jid: row.jid) }
            }

        case .copyAddress(let jid):
            UIPasteboard.general.string = jid
            router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: "Rooms.people.copied", defaultValue: "Address copied")))
        }
    }

    private func openChat(_ jid: BareJID) {
        router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: room.owner, peer: jid))
    }
}

/// What the member card asked for, done once it is down.
private enum AfterCard {
    case message(BareJID)
    case mention(String)
}

/// A row of the members page: the member, a tap for their card, the "…"
/// and a long press for their menu. Equal while the member and the menu
/// are, so a presence redraws only the rows it changed, menus and all.
private struct RoomMemberListRow: View {
    let member: RoomMemberRowView
    let items: [RoomPeople.Item]
    let onOpen: () -> Void
    let onSelect: (RoomPeople.Item) -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Button(action: onOpen) {
                member
            }
            .buttonStyle(.plain)
            if !items.isEmpty {
                Menu {
                    RoomMemberMenuContent(items: items, onSelect: onSelect)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Rooms.people.actions", defaultValue: "Actions for this person"))
            }
        }
        .contextMenu {
            if !items.isEmpty {
                RoomMemberMenuContent(items: items, onSelect: onSelect)
            }
        }
    }
}

extension RoomMemberListRow: @MainActor Equatable {
    /// What the row draws; its actions act on the same member while it is.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.member == rhs.member && lhs.items == rhs.items
    }
}

/// The members page's find field: slim, under the title, the glass inside
/// it and "2 of 14" at its end while it filters (muc-details.ts `.filter`).
struct RoomPeopleFindField: View {
    @Binding var text: String
    let count: String?

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .accessibilityHidden(true)
            TextField(String(localized: "Rooms.people.find", defaultValue: "Find someone"), text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if let count {
                Text(count)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: .globalCancel))
            }
        }
        .font(SharedStyle.Fonts.body3)
        .padding(.horizontal, SharedStyle.Spacing.default)
        .frame(minHeight: 36)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous))
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.bottom, SharedStyle.Spacing.halfBig)
    }
}

/// The ban list, for admins: who is banned and why, and Lift.
struct RoomBanListScreen: View {
    @Environment(\.router) private var router
    @ObservedObject var room: RoomViewModel

    var body: some View {
        List {
            if let list = room.state.outcasts {
                if list.isEmpty {
                    Text(String(localized: "Rooms.banned.none", defaultValue: "Nobody is banned."))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(list) { item in
                            banRow(item)
                        }
                    } header: {
                        HStack(spacing: SharedStyle.Spacing.medium) {
                            Image(systemName: "nosign")
                            Text(String(localized: "Rooms.banned", defaultValue: "Banned"))
                            Text(list.count, format: .number)
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .background(SharedStyle.Colors.Background.light)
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
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }

    private func banRow(_ item: RoomListItem) -> some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            if let jid = try? BareJID(item.jid) {
                SharedAvatarView(iconType: .charCircle(jid), iconSize: .small, letterSource: item.jid)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.jid)
                    .font(SharedStyle.Fonts.body2semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                if !item.reason.isEmpty {
                    Text("“\(item.reason)”")
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Button(String(localized: "Rooms.banned.lift", defaultValue: "Lift")) {
                Task { await room.unban(item.jid) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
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
                    HStack(spacing: SharedStyle.Spacing.default) {
                        if let jid = try? BareJID(subscriber.jid) {
                            SharedAvatarView(iconType: .charCircle(jid), iconSize: .small, letterSource: subscriber.nick.isEmpty ? subscriber.jid : subscriber.nick)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(subscriber.nick.isEmpty ? subscriber.jid : subscriber.nick)
                                .font(SharedStyle.Fonts.body2semibold)
                                .lineLimit(1)
                            Text(subscriber.jid)
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .lineLimit(1)
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Rooms.subscribers", defaultValue: "Subscribers"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) { router.dismissScreen() }
            }
        )
        .task { await room.loadSubscribers() }
    }
}
