import SwiftfulRouting
import SwiftUI
import UIKit

/// A group's members (web's muc-details.ts people page) on the kit: the bar with the count and a field to find
/// someone under it; Invite… first, the voice requests, then owners, admins, moderators, participants and visitors,
/// the members who are out, and the people this account blocks under Ignored, dimmed. A tap opens the member's
/// card as the next page; the "…" and a long press their menu. A Mention or a chat opened leaves the page.
struct RoomMembersScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    /// the nicks' colours and letters: the rows are drawn from values
    @ObservedObject private var authors: RoomAuthorsModel
    /// "@nick" into the chat's field; nil where the page was not opened from the chat
    var onMention: ((String) -> Void)?

    @StateObject private var blocking: BlockingStore
    @State private var query = ""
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
                    KitActionRow(title: String(localized: "Rooms.people.invite", defaultValue: "Invite…"), systemImage: "person.badge.plus") {
                        showsInvite = true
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
                    RoomPeopleSection.header(group.section, count: group.rows.count)
                }
            }
            if sections.isEmpty {
                KitSectionNote(text: RoomPeople.emptyText(room.state, filtering: !query.isEmpty))
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .scrollDismissesKeyboard(.immediately)
        .kitPageChromeStrip(String(localized: "Rooms.members.title", defaultValue: "Members"), subtitle: total > 0 ? total.formatted() : nil, strip: {
            VStack(spacing: SharedStyle.Space.x4) {
                KitSearchField(prompt: String(localized: "Rooms.people.find", defaultValue: "Find someone"), text: $query)
                if !query.isEmpty {
                    Text(RoomPeople.filterCount(shown: shown, total: total))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x6)
        })
        .task {
            await room.start()
            await room.loadMembers()
        }
        .task {
            await blocking.load(account: room.owner)
        }
        .onDisappear { room.stop() }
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
                        router.showStatusToast(.normal(iconName: "person.badge.plus", title: String(localized: "Rooms.invite.sent", defaultValue: "Invitations sent")))
                    }
                }
            }
            .environmentObject(env)
        }
        .roomInviteFailures($inviteFailures)
        .occupantActionConfirmation($pending, room: room)
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }

    /// who asks to write: the nick, Deny and Allow in words at the row's end
    private var voiceRequestsSection: some View {
        Section {
            ForEach(room.state.voiceRequests) { request in
                KitRow(title: request.nick, leading: { EmptyView() }, trailing: {
                    HStack(spacing: SharedStyle.Space.x4) {
                        Button(String(localized: "Rooms.voice.deny", defaultValue: "Deny")) {
                            Task { await room.answer(request, allow: false) }
                        }
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        Button(String(localized: "Rooms.voice.allow", defaultValue: "Allow")) {
                            Task { await room.answer(request, allow: true) }
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    .buttonStyle(.borderless)
                    .font(SharedStyle.Fonts.body)
                })
                .accessibilityElement(children: .contain)
            }
        } header: {
            KitSectionHeader(title: String(localized: "Rooms.voice.requests", defaultValue: "Asking to write"), systemImage: "hand.raised", count: room.state.voiceRequests.count)
        }
    }

    private func memberRow(_ row: RoomPresentation.MemberRow, isIgnored: Bool) -> some View {
        RoomMemberListRow(
            member: RoomMemberRowView(row: row, room: room, avatars: env.avatars, isIgnored: isIgnored),
            items: RoomPeople.menu(for: row, in: room.state, canMention: onMention != nil),
            onOpen: { router.showMemberCard(row, room: room, in: modal, onMention: onMention) },
            onSelect: { select($0, on: row) }
        )
        .equatable()
        .listRowInsets(EdgeInsets(top: SharedStyle.Space.x4, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x4, trailing: SharedStyle.Space.x4))
    }

    private func select(_ item: RoomPeople.Item, on row: RoomPresentation.MemberRow) {
        switch item {
        case .message(let jid):
            if let peer = try? BareJID(jid) { openChat(peer) }

        case .mention(let nick):
            mention(nick)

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

    /// a chat on the window: the modal goes first
    private func openChat(_ jid: BareJID) {
        router.leaveModal(modal) { [env, room, chatPane] router in
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: room.owner, peer: jid))
        }
    }

    /// "@nick" into the chat's field, the page gone first
    private func mention(_ nick: String) {
        router.leaveModal(modal) { [onMention] router in
            onMention?(nick)
            if modal == nil { router.dismissScreen() }
        }
    }
}

/// A row of the members page: the member, pressed for their card, the "…" and a long press for their menu. Equal
/// while the member and the menu are, so a presence redraws only the rows it changed.
private struct RoomMemberListRow: View {
    let member: RoomMemberRowView
    let items: [RoomPeople.Item]
    let onOpen: () -> Void
    let onSelect: (RoomPeople.Item) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                member
            }
            .buttonStyle(.plain)
            if !items.isEmpty {
                Menu {
                    RoomMemberMenuContent(items: items, onSelect: onSelect)
                } label: {
                    KitBarGlyph(systemImage: "ellipsis", tint: SharedStyle.Colors.Text.sub)
                }
                .buttonStyle(.borderless)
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
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.member == rhs.member && lhs.items == rhs.items
    }
}

/// Who is banned, for admins: the address, the reason quoted, Lift at the row's end.
struct RoomBanListScreen: View {
    @Environment(\.router) private var router
    @ObservedObject var room: RoomViewModel

    var body: some View {
        List {
            if let list = room.state.outcasts {
                if list.isEmpty {
                    KitSectionNote(text: String(localized: "Rooms.banned.none", defaultValue: "Nobody is banned"))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(list) { item in
                            banRow(item)
                        }
                    } header: {
                        KitSectionHeader(title: String(localized: "Rooms.banned", defaultValue: "Banned"), systemImage: "nosign", count: list.count)
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(String(localized: "Rooms.banned", defaultValue: "Banned"))
        // listening while up: a Lift is shown by its AffiliationChanged, and the page under this one stopped on leaving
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
        KitRow(title: item.jid, subtitle: item.reason.isEmpty ? nil : "“\(item.reason)”") {
            if let jid = try? BareJID(item.jid) {
                SharedAvatarView(iconType: .charCircle(jid), iconSize: .small, letterSource: item.jid)
                    .accessibilityHidden(true)
            }
        } trailing: {
            Button(String(localized: "Rooms.banned.lift", defaultValue: "Lift")) {
                Task { await room.unban(item.jid) }
            }
            .buttonStyle(.borderless)
            .font(SharedStyle.Fonts.body)
            .foregroundStyle(SharedStyle.Colors.Elements.active)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Who follows the group on MUC/Sub (ejabberd), for admins: their nick and address.
struct RoomSubscribersScreen: View {
    @ObservedObject var room: RoomViewModel

    var body: some View {
        List {
            if let subscribers = room.subscribers {
                if subscribers.isEmpty {
                    KitSectionNote(text: String(localized: "Rooms.subscribers.none", defaultValue: "Nobody follows this group"))
                        .listRowBackground(Color.clear)
                }
                ForEach(subscribers, id: \.jid) { subscriber in
                    let name = subscriber.nick.isEmpty ? subscriber.jid : subscriber.nick
                    KitRow(title: name, subtitle: subscriber.nick.isEmpty ? nil : subscriber.jid) {
                        if let jid = try? BareJID(subscriber.jid) {
                            SharedAvatarView(iconType: .charCircle(jid), iconSize: .small, letterSource: name)
                                .accessibilityHidden(true)
                        }
                    } trailing: {
                        EmptyView()
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(String(localized: "Rooms.subscribers", defaultValue: "Subscribers"))
        .task { await room.loadSubscribers() }
    }
}
