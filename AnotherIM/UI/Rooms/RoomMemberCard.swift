import SwiftfulRouting
import SwiftUI
import UIKit

/// A member's card on the kit, a page and not a second sheet (member card note, 2026-11-17): from group info and
/// from the members it is the next page with Back; from the chat it is the one sheet, with the cross. The picture
/// with the dot, the nick in its colour with "(you)", their role and affiliation as tags, the real address and their
/// status; Private message, Mention and Copy address; the moderation the room grants us on them (web's
/// `#occupantMenu`), a kick, a ban or a membership taken away asked first; Report… last, or why there is no one to
/// report.
struct RoomMemberCard: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    @ObservedObject private var authors: RoomAuthorsModel
    /// the occupant's nick; "" for a member who is out (then `memberJID` names them)
    let nick: String
    var memberJID: String?
    /// "@nick" into the chat's field; nil where the card was not opened from the chat
    var onMention: ((String) -> Void)?
    /// off in the private message's own info, which is that chat
    var offersPrivateMessage = true

    @State private var pending: PendingOccupantAction?
    @State private var copied = false
    @State private var reportRequest: ReportRequest?

    init(room: RoomViewModel, nick: String, memberJID: String? = nil, onMention: ((String) -> Void)? = nil, offersPrivateMessage: Bool = true) {
        self.room = room
        _authors = ObservedObject(wrappedValue: room.authors)
        self.nick = nick
        self.memberJID = memberJID
        self.onMention = onMention
        self.offersPrivateMessage = offersPrivateMessage
    }

    var body: some View {
        KitForm {
            if let row {
                headSection(row)
                moderationSection(row)
                if let report = ReportRequest.member(row, account: room.owner) {
                    reportSection(report)
                }
            } else {
                KitSectionNote(text: String(localized: "Rooms.people.gone", defaultValue: "They are no longer in this group"))
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(String(localized: "Rooms.member.title", defaultValue: "Member"))
        .occupantActionConfirmation($pending, room: room) { action in
            if action == .kick || action == .ban { leave() }
        }
        // the card goes with the report; the toast is shown where it lands, not on the card, which is gone
        .reportSheet($reportRequest, showsToast: !isModalRoot) { outcome in
            leave { $0.showStatusToast(.normal(iconName: "hand.raised.fill", title: outcome.toastTitle)) }
        }
    }

    /// the row the members page draws for them, so the card says what the list says
    private var row: RoomPresentation.MemberRow? {
        let rows = room.memberRows
        if !nick.isEmpty {
            return rows.first { $0.occupant?.nick == nick }
        }
        guard let memberJID = memberJID?.lowercased() else { return nil }
        return rows.first { $0.jid == memberJID }
    }

    private func headSection(_ row: RoomPresentation.MemberRow) -> some View {
        let items = RoomPeople.menu(for: row, in: room.state, canMention: onMention != nil)
            .filter { $0.action == nil && (offersPrivateMessage || !$0.isPrivateMessage) }
        return Section {
            KitProfileHead(
                name: row.isSelf ? "\(row.displayName) \(String(localized: "Rooms.people.you", defaultValue: "(you)"))" : row.displayName,
                address: row.jid.isEmpty ? nil : row.jid,
                picture: {
                    RoomMemberAvatar(
                        avatars: env.avatars, row: row, letterKey: authors.letterKey(forNick: row.displayName),
                        owner: room.owner, size: .large, ring: Color(.systemGroupedBackground)
                    )
                },
                below: {
                    VStack(spacing: SharedStyle.Space.x12) {
                        tags(row)
                        let status = row.status.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !status.isEmpty {
                            Text(verbatim: "“\(status)”")
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                                .lineLimit(3)
                        }
                        if !items.isEmpty {
                            actions(items)
                                .padding(.top, SharedStyle.Space.x4)
                        }
                    }
                }
            )
        }
    }

    /// their role and affiliation, or Not here for a member who is out
    private func tags(_ row: RoomPresentation.MemberRow) -> some View {
        HStack(spacing: SharedStyle.Space.x6) {
            KitTag(text: row.occupant != nil ? RoomPeople.roleLabel(row.role) : String(localized: "Rooms.section.offline", defaultValue: "Not here"))
            if let affiliation = RoomPeople.affiliationLabel(row.affiliation) {
                KitTag(text: affiliation, tint: SharedStyle.Colors.Elements.active)
            }
        }
    }

    private func actions(_ items: [RoomPeople.Item]) -> some View {
        HStack(spacing: SharedStyle.Space.x8) {
            ForEach(items, id: \.self) { item in
                let label = item.label
                KitActionButton(systemImage: copied && item.isCopy ? "checkmark" : label.systemImage, title: label.title) {
                    select(item)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func moderationSection(_ row: RoomPresentation.MemberRow) -> some View {
        let actions = RoomPeople.actions(for: row, in: room.state)
        if !actions.isEmpty {
            Section {
                ForEach(actions, id: \.self) { action in
                    KitActionRow(title: action.title, systemImage: action.systemImage, role: action.isDestructive ? .destructive : nil) {
                        perform(action, on: row)
                    }
                }
            }
        }
    }

    /// Report…, or, where the room hides their address, why it is not offered
    private func reportSection(_ report: ReportRequest) -> some View {
        let hidden = if case .hiddenAddress = report { true } else { false }
        return KitSection(note: hidden ? String(
            localized: "Report.hidden.footer",
            defaultValue: "This group does not show you their address, so they can't be reported to your server. Ask the group's moderators"
        ) : nil) {
            KitActionRow(title: String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", role: .destructive) {
                reportRequest = report
            }
            .disabled(hidden)
            .opacity(hidden ? SharedStyle.Dim.muted : 1)
        }
    }

    private func select(_ item: RoomPeople.Item) {
        switch item {
        case .privateMessage(let nick):
            router.showPrivateMessage(nick: nick, room: room, env: env, in: modal, pane: chatPane)

        case .mention(let nick):
            mention(nick)

        case .action:
            break

        case .copyAddress(let jid):
            UIPasteboard.general.string = jid
            copied = true
        }
    }

    private func perform(_ action: OccupantAction, on row: RoomPresentation.MemberRow) {
        let nick = row.occupant?.nick ?? ""
        if action.isDestructive {
            pending = PendingOccupantAction(action: action, nick: nick, jid: row.jid, name: row.displayName)
        } else {
            Task { await room.perform(action, nick: nick, jid: row.jid) }
        }
    }

    /// off the card: the modal closed, `then` on its opener, or the page popped
    private func leave(then next: ((AnyRouter) -> Void)? = nil) {
        if isModalRoot, let modal {
            modal.close(from: router, then: next)
        } else {
            router.dismissScreen()
        }
    }

    private func mention(_ nick: String) {
        router.leaveModal(modal) { [onMention] router in
            onMention?(nick)
            if modal == nil { router.dismissScreen() }
        }
    }
}

extension AnyRouter {
    /// the private message with `nick` through the room, its row where the list has one, else a new one (js `openPm`);
    /// the modal goes first
    @MainActor
    func showPrivateMessage(nick: String, room: RoomViewModel, env: AppEnvironment, in modal: SharedModal?, pane: ChatPane?) {
        let entry = env.heldChatRow?(room.owner, RoomAddress.occupant(room: room.roomJID, nick: nick))
            ?? ChatEntry.privateMessage(room: room.room, nick: nick, roomName: room.title)
        leaveModal(modal) { router in
            guard let chat = ChatViewModel(appEnv: env, owner: room.owner, privateChat: entry) else { return }
            router.showChat(in: pane, chat)
        }
    }

    /// A member's card: the next page of the modal or of the stack the list is in.
    @MainActor
    func showMemberCard(_ row: RoomPresentation.MemberRow, room: RoomViewModel, in modal: SharedModal?, onMention: ((String) -> Void)?) {
        let nick = row.occupant != nil ? row.nick : ""
        let jid = row.member?.jid
        if let modal {
            showModal(in: modal) {
                RoomMemberCard(room: room, nick: nick, memberJID: jid, onMention: onMention)
            }
        } else {
            showScreen(.push) { _ in
                RoomMemberCard(room: room, nick: nick, memberJID: jid, onMention: onMention)
            }
        }
    }
}
