import SwiftfulRouting
import SwiftUI
import UIKit

/// A member's card (§5.6), laid out as the contact page is: the picture
/// with its presence dot, the nick in its colour, their role and
/// affiliation as chips, the real JID and their status; the tiles to write
/// to them, mention them and copy their address; then the moderation the
/// room grants us on them (anotherim-js muc-details.ts `#occupantMenu`). A
/// kick, a ban or a membership taken away is confirmed and may carry a reason.
/// Report… is last: their real JID where the room shows it, else the card
/// says why there is no one to report.
struct RoomMemberCard: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    /// The nick's colour in the header.
    @ObservedObject private var authors: RoomAuthorsModel
    /// The occupant's nick; `""` for a member who is out (then `memberJID` names them).
    let nick: String
    var memberJID: String?
    /// "@nick" into the chat's field; `nil` where the card was not opened from the chat.
    var onMention: ((String) -> Void)?

    @State private var pending: PendingOccupantAction?
    @State private var copied = false
    @State private var reportRequest: ReportRequest?

    init(room: RoomViewModel, nick: String, memberJID: String? = nil, onMention: ((String) -> Void)? = nil) {
        self.room = room
        _authors = ObservedObject(wrappedValue: room.authors)
        self.nick = nick
        self.memberJID = memberJID
        self.onMention = onMention
    }

    var body: some View {
        List {
            if let row {
                let items = RoomPeople.menu(for: row, in: room.state, canMention: onMention != nil)
                Section {
                    VStack(spacing: SharedStyle.Spacing.big) {
                        header(row)
                        tiles(items)
                    }
                    .listRowInsets(EdgeInsets())
                }
                .listRowBackground(Color.clear)

                let actions = RoomPeople.actions(for: row, in: room.state)
                if !actions.isEmpty {
                    Section {
                        ForEach(actions, id: \.self) { action in
                            let run = { perform(action, on: row) }
                            if action.isDestructive {
                                InfoLinkRow.destructive(action.title, systemImage: action.systemImage, action: run)
                            } else {
                                InfoLinkRow.accent(action.title, systemImage: action.systemImage, action: run)
                            }
                        }
                    }
                }

                if let report = ReportRequest.member(row, account: room.owner) {
                    reportSection(report)
                }
            } else {
                Text(String(localized: "Rooms.people.gone", defaultValue: "They are no longer in this group."))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, SharedStyle.Spacing.halfBig, for: .scrollContent)
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: "Rooms.member.title", defaultValue: "Member"))
        .occupantActionConfirmation($pending, room: room) { action in
            if action == .kick || action == .ban { leave() }
        }
        // The card goes with the report; the toast is shown where it lands
        // (the chat's, under a modal), not on the card, which is gone.
        .reportSheet($reportRequest, showsToast: !isModalRoot) { outcome in
            leave { $0.showStatusToast(.normal(iconName: "hand.raised.fill", title: outcome.toastTitle)) }
        }
    }

    /// Off the card: the modal closed, `then` on its opener, or the page popped.
    private func leave(then next: ((AnyRouter) -> Void)? = nil) {
        if isModalRoot, let modal {
            modal.close(from: router, then: next)
        } else {
            router.dismissScreen()
        }
    }

    private func openChat(_ jid: BareJID) {
        router.leaveModal(modal) { [env, room, chatPane] router in
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: room.owner, peer: jid))
        }
    }

    private func mention(_ nick: String) {
        router.leaveModal(modal) { [onMention] router in
            onMention?(nick)
            if modal == nil { router.dismissScreen() }
        }
    }

    /// Report…, or, where the room hides their address, why it is not offered.
    private func reportSection(_ report: ReportRequest) -> some View {
        let hidden = if case .hiddenAddress = report { true } else { false }
        return SharedSection {
            InfoLinkRow.destructive(String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble") {
                reportRequest = report
            }
            .disabled(hidden)
            .opacity(hidden ? 0.5 : 1)
        } footer: {
            if hidden {
                Text(String(
                    localized: "Report.hidden.footer",
                    defaultValue: "This group does not show you their address, so they can't be reported to your server. Ask the group's moderators."
                ))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    /// The row the members page would draw for them, so the card says what the list says.
    private var row: RoomPresentation.MemberRow? {
        let rows = room.memberRows
        if !nick.isEmpty {
            return rows.first { $0.occupant?.nick == nick }
        }
        guard let memberJID = memberJID?.lowercased() else { return nil }
        return rows.first { $0.jid == memberJID }
    }

    private func header(_ row: RoomPresentation.MemberRow) -> some View {
        VStack(spacing: SharedStyle.Spacing.small) {
            RoomMemberAvatar(
                avatars: env.avatars, row: row, letterKey: authors.letterKey(forNick: row.displayName),
                owner: room.owner, size: .large, ring: Color(.systemGroupedBackground)
            )
                .padding(.bottom, SharedStyle.Spacing.small)
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Spacing.medium) {
                Text(row.displayName)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                    .foregroundStyle(authors.color(forNick: row.nick) ?? SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if row.isSelf {
                    Text(String(localized: "Rooms.people.you", defaultValue: "(you)"))
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            chips(row)
            if !row.jid.isEmpty {
                Text(row.jid)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            let status = row.status.trimmingCharacters(in: .whitespacesAndNewlines)
            if !status.isEmpty {
                Text("“\(status)”")
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SharedStyle.Padding.default)
    }

    /// Their role and affiliation (muc-details.ts `#youCard`'s chips), or "Not here" for a member who is out.
    private func chips(_ row: RoomPresentation.MemberRow) -> some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            if row.occupant != nil {
                RoomChip(text: RoomPeople.roleLabel(row.role))
            } else {
                RoomChip(text: String(localized: "Rooms.section.offline", defaultValue: "Not here"))
            }
            if let affiliation = RoomPeople.affiliationLabel(row.affiliation) {
                RoomChip(text: affiliation, tint: SharedStyle.Colors.Elements.active)
            }
        }
    }

    @ViewBuilder
    private func tiles(_ items: [RoomPeople.Item]) -> some View {
        let talk = items.filter { if case .action = $0 { return false } else { return true } }
        if !talk.isEmpty {
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                ForEach(talk, id: \.self) { item in
                    Button {
                        select(item)
                    } label: {
                        let label = RoomMemberMenuContent.label(item)
                        ContactActionTileLabel(
                            systemImage: copied && item.isCopy ? "checkmark" : label.systemImage,
                            title: label.title
                        )
                    }
                    .buttonStyle(ContactActionTileStyle())
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }

    private func select(_ item: RoomPeople.Item) {
        switch item {
        case .message(let jid):
            if let peer = try? BareJID(jid) { openChat(peer) }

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
}

private extension RoomPeople.Item {
    var isCopy: Bool {
        if case .copyAddress = self { return true }
        return false
    }
}

extension AnyRouter {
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
