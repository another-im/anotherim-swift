import SwiftUI

/// A member's picture with their presence dot (web's muc-details.ts `.pic.face`): their own where the room shows
/// who they are, else letters keyed by the nick, as the chat draws authors; no dot for a member who is out.
struct RoomMemberAvatar: View {
    /// not observed (`PeerAvatarView`)
    let avatars: AvatarService
    let row: RoomPresentation.MemberRow
    /// the letters' key where the room hides the address (`RoomAuthorsModel.letterKey`)
    let letterKey: BareJID?
    let owner: BareJID
    var size: SharedListRowIconSize = .small
    /// what the dot's ring is cut from: the row's ground
    var ring = Color(.secondarySystemGroupedBackground)

    var body: some View {
        picture
            .overlay(alignment: .bottomTrailing) {
                if row.occupant != nil {
                    KitPresenceDot(show: row.show, ring: ring)
                        .offset(x: SharedStyle.Space.x2, y: SharedStyle.Space.x2)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        if let jid = realJID {
            PeerAvatarView(avatars: avatars, jid: jid, account: owner, iconSize: size, letterSource: row.displayName)
        } else if let key = letterKey {
            SharedAvatarView(iconType: .charCircle(key), iconSize: size, letterSource: row.displayName)
        }
    }

    private var realJID: BareJID? {
        if !row.jid.isEmpty { return try? BareJID(row.jid) }
        return row.isSelf ? owner : nil
    }
}

/// a private message's picture in the chat's header: the occupant's as the members page draws it, their letter while
/// the room has not said who is in it
struct PrivateChatAvatar: View {
    @ObservedObject var room: RoomViewModel
    let nick: String
    let avatars: AvatarService

    var body: some View {
        if let row = room.memberRows.first(where: { $0.occupant?.nick == nick }) {
            RoomMemberAvatar(
                avatars: avatars, row: row, letterKey: room.authors.letterKey(forNick: nick), owner: room.owner,
                ring: Color(.systemBackground)
            )
        } else {
            SharedAvatarView(iconType: .charCircle(room.authors.letterKey(forNick: nick) ?? room.room), iconSize: .small, letterSource: nick)
        }
    }
}

/// One member (web's muc-details.ts `#occupant`): the picture and its dot, the nick in its XEP-0392 colour with
/// "(you)" and the rank's mark, under it the real address where the room gives it, else their own status, quoted.
/// "(you)" and the mark keep their size and the nick gives way. Drawn from values: a presence redraws the rows it
/// changed.
struct RoomMemberRowView: View {
    let row: RoomPresentation.MemberRow
    let avatars: AvatarService
    let owner: BareJID
    /// the nick's colour, `#rrggbb`; nil until known
    let color: String?
    let letterKey: BareJID?
    var isIgnored = false

    init(row: RoomPresentation.MemberRow, room: RoomViewModel, avatars: AvatarService, isIgnored: Bool = false) {
        self.row = row
        self.avatars = avatars
        owner = room.owner
        color = room.authors.colors[row.nick]
        letterKey = room.authors.letterKey(forNick: row.displayName)
        self.isIgnored = isIgnored
    }

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            RoomMemberAvatar(avatars: avatars, row: row, letterKey: letterKey, owner: owner)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                HStack(spacing: SharedStyle.Space.x6) {
                    Text(row.displayName)
                        .font(SharedStyle.Fonts.body.weight(.semibold))
                        .foregroundStyle(color.flatMap(Color.init(hexString:)) ?? SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    if row.isSelf {
                        Text(String(localized: "Rooms.people.you", defaultValue: "(you)"))
                            .font(SharedStyle.Fonts.body)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .fixedSize()
                    }
                    if let mark = RoomPeople.Mark(rank: row.rank) {
                        RoomRankMark(mark: mark)
                    }
                }
                if !secondLine.isEmpty {
                    Text(secondLine)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: SharedStyle.Size.hitTarget)
        .opacity(isIgnored ? SharedStyle.Dim.muted : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var secondLine: String {
        if !row.jid.isEmpty { return row.jid }
        let status = row.status.trimmingCharacters(in: .whitespacesAndNewlines)
        return status.isEmpty ? "" : "“\(status)”"
    }
}

extension RoomMemberRowView: @MainActor Equatable {
    /// what the row draws, for `.equatable()`
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.avatars === rhs.avatars && lhs.owner == rhs.owner
            && lhs.color == rhs.color && lhs.letterKey == rhs.letterKey && lhs.isIgnored == rhs.isIgnored
    }
}

/// The rank's mark after a nick (web's `.rank`): the owner's crown amber, a shield in the accent, the rest quiet;
/// one box for every mark, so they sit at one size.
struct RoomRankMark: View {
    let mark: RoomPeople.Mark

    var body: some View {
        let side = SharedStyle.Fonts.element(16)
        Image(systemName: mark.systemImage)
            .font(SharedStyle.Fonts.caption.weight(.semibold))
            .foregroundStyle(Self.color(mark))
            .frame(minWidth: side, minHeight: side)
            .fixedSize()
            .accessibilityLabel(mark.label)
    }

    static func color(_ mark: RoomPeople.Mark) -> Color {
        switch mark {
        case .owner: SharedStyle.Colors.Status.orange
        case .admin, .moderator: SharedStyle.Colors.Elements.active
        case .participant, .visitor: SharedStyle.Colors.Text.sub
        }
    }
}

/// A nick and its role and affiliation as tags (web's `#youCard`): on one line while they fit, else the nick on its
/// own line and the tags, never squeezed, under it.
struct RoomSelfLine: View {
    let nick: String
    let color: Color?
    let role: String
    let affiliation: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SharedStyle.Space.x8) {
                name.fixedSize()
                tags
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                name
                tags
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(nick)
            .font(SharedStyle.Fonts.body.weight(.semibold))
            .foregroundStyle(color ?? SharedStyle.Colors.Text.main)
            .lineLimit(1)
    }

    private var tags: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            KitTag(text: role)
                .fixedSize()
            if let affiliation {
                KitTag(text: affiliation, tint: SharedStyle.Colors.Elements.active)
                    .fixedSize()
            }
        }
    }
}

/// A heading of the members page: its mark, its words, its count.
enum RoomPeopleSection {
    static func header(_ section: RoomPresentation.MemberSection, count: Int) -> KitSectionHeader {
        KitSectionHeader(title: title(section), systemImage: systemImage(section), count: count)
    }

    static func title(_ section: RoomPresentation.MemberSection) -> String {
        switch section {
        case .owners: String(localized: "Rooms.section.owners", defaultValue: "Owners")
        case .admins: String(localized: "Rooms.section.admins", defaultValue: "Admins")
        case .moderators: String(localized: "Rooms.section.moderators", defaultValue: "Moderators")
        case .participants: String(localized: "Rooms.people.section.participants", defaultValue: "Participants")
        case .visitors: String(localized: "Rooms.people.section.visitors", defaultValue: "Visitors")
        case .offline: String(localized: "Rooms.section.offline", defaultValue: "Not here")
        case .ignored: String(localized: "Rooms.people.section.ignored", defaultValue: "Ignored")
        }
    }

    /// web's `SECTION_ICON`, a crown for the owners and a moon for who is out
    static func systemImage(_ section: RoomPresentation.MemberSection) -> String {
        switch section {
        case .owners: "crown"
        case .admins, .moderators: "shield"
        case .participants: "person"
        case .visitors: "eye"
        case .offline: "moon.zzz"
        case .ignored: "eye.slash"
        }
    }
}

// MARK: - A member's menu

extension OccupantAction {
    /// the menu's words (web's `#occupantMenu`); an ellipsis where a question follows
    var title: String {
        switch self {
        case .kick: String(localized: "Rooms.people.kick", defaultValue: "Kick…")
        case .ban: String(localized: "Rooms.action.ban", defaultValue: "Ban…")
        case .grantVoice: String(localized: "Rooms.people.grantVoice", defaultValue: "Grant voice")
        case .revokeVoice: String(localized: "Rooms.people.revokeVoice", defaultValue: "Revoke voice")
        case .makeModerator: String(localized: "Rooms.action.makeModerator", defaultValue: "Make moderator")
        case .revokeModerator: String(localized: "Rooms.action.revokeModerator", defaultValue: "Remove moderator")
        case .grantMembership: String(localized: "Rooms.people.grantMembership", defaultValue: "Grant membership")
        case .revokeMembership: String(localized: "Rooms.people.revokeMembership.menu", defaultValue: "Revoke membership…")
        case .makeAdmin: String(localized: "Rooms.action.makeAdmin", defaultValue: "Make admin")
        case .makeOwner: String(localized: "Rooms.action.makeOwner", defaultValue: "Make owner")
        case .removeAdmin: String(localized: "Rooms.action.removeAdmin", defaultValue: "Remove admin")
        }
    }

    var systemImage: String {
        switch self {
        case .kick: "person.badge.minus"
        case .ban: "nosign"
        case .grantVoice: "mic"
        case .revokeVoice: "mic.slash"
        case .makeModerator: "shield"
        case .revokeModerator, .removeAdmin: "shield.slash"
        case .grantMembership: "person.badge.plus"
        case .revokeMembership: "person.crop.circle.badge.minus"
        case .makeAdmin: "shield.lefthalf.filled"
        case .makeOwner: "crown"
        }
    }

    /// the question's title, naming whom
    func confirmTitle(_ name: String) -> String {
        switch self {
        case .kick: String(localized: "Rooms.people.kick.title", defaultValue: "Kick \(name)")
        case .ban: String(localized: "Rooms.people.ban.title", defaultValue: "Ban \(name)")
        default: String(localized: "Rooms.people.revokeMembership", defaultValue: "Revoke membership")
        }
    }

    var confirmMessage: String {
        switch self {
        case .kick: String(localized: "Rooms.people.kick.message", defaultValue: "Reason (optional). A kick only lasts until they walk back in")
        case .ban: String(localized: "Rooms.people.ban.message", defaultValue: "Reason (optional). A ban keeps them out until it is lifted")
        default: String(localized: "Rooms.action.revokeMembership.hint", defaultValue: "In a members-only group they will be put out")
        }
    }

    var confirmButton: String {
        switch self {
        case .kick: String(localized: "Rooms.people.kick.confirm", defaultValue: "Kick")
        case .ban: String(localized: "Rooms.people.ban.confirm", defaultValue: "Ban")
        default: String(localized: "Rooms.people.revokeMembership", defaultValue: "Revoke membership")
        }
    }
}

/// A member's menu in web's groups: writing to them, the moderation, the destructive moderation, the address.
enum RoomMemberMenu {
    static func entries(_ items: [RoomPeople.Item], onSelect: @escaping (RoomPeople.Item) -> Void) -> [KitMenuEntry] {
        let groups: [(String, [RoomPeople.Item])] = [
            ("talk", items.filter(\.isTalk)),
            ("act", items.filter { $0.action.map { !$0.isDestructive } ?? false }),
            ("destructive", items.filter { $0.action?.isDestructive ?? false }),
            ("copy", items.filter(\.isCopy))
        ]
        return groups.filter { !$0.1.isEmpty }.enumerated().flatMap { index, group -> [KitMenuEntry] in
            let lines: [KitMenuEntry] = group.1.map { item in
                let label = item.label
                return .item(KitMenuItem(
                    id: "\(group.0).\(String(describing: item))",
                    title: label.title,
                    systemImage: label.systemImage,
                    role: item.action?.isDestructive == true ? .destructive : .normal
                ) {
                    onSelect(item)
                })
            }
            return index == 0 ? lines : [.separator(group.0)] + lines
        }
    }
}

extension RoomPeople.Item {
    var label: (title: String, systemImage: String) {
        switch self {
        case .privateMessage: (String(localized: "Rooms.people.message", defaultValue: "Private message"), "bubble.left")
        case .mention: (String(localized: "Rooms.message.mention", defaultValue: "Mention"), "at")
        case .action(let action): (action.title, action.systemImage)
        case .copyAddress: (String(localized: "Rooms.people.copyAddress", defaultValue: "Copy address"), "document.on.document")
        }
    }

    var isTalk: Bool {
        switch self {
        case .privateMessage, .mention: true
        default: false
        }
    }

    var isCopy: Bool {
        if case .copyAddress = self { return true }
        return false
    }

    var isPrivateMessage: Bool {
        if case .privateMessage = self { return true }
        return false
    }

    var action: OccupantAction? {
        if case .action(let action) = self { return action }
        return nil
    }
}

// MARK: - Asking before a kick, a ban, a membership taken away

/// A moderation waiting for its question: what, on whom.
struct PendingOccupantAction: Identifiable, Equatable {
    let action: OccupantAction
    /// the occupant's nick; "" for a member who is out
    let nick: String
    /// their bare address, where known
    let jid: String
    /// how the question names them
    let name: String

    var id: String { "\(action.rawValue):\(nick):\(jid)" }
}

extension View {
    /// The question before a destructive moderation (web's `#ask`): what it does, an optional reason, then the room
    /// is asked.
    func occupantActionConfirmation(_ pending: Binding<PendingOccupantAction?>, room: RoomViewModel, onDone: ((OccupantAction) -> Void)? = nil) -> some View {
        modifier(OccupantActionConfirmation(pending: pending, room: room, onDone: onDone))
    }
}

private struct OccupantActionConfirmation: ViewModifier {
    @Binding var pending: PendingOccupantAction?
    @ObservedObject var room: RoomViewModel
    let onDone: ((OccupantAction) -> Void)?
    @State private var reason = ""

    func body(content: Content) -> some View {
        content
            .alert(
                pending.map { $0.action.confirmTitle($0.name) } ?? "",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                presenting: pending
            ) { item in
                TextField(String(localized: "Rooms.reason.placeholder", defaultValue: "Reason (optional)"), text: $reason)
                Button(.globalCancel, role: .cancel) { reason = "" }
                Button(item.action.confirmButton, role: .destructive) {
                    let given = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                    reason = ""
                    Task {
                        await room.perform(item.action, nick: item.nick, jid: item.jid, reason: given.isEmpty ? nil : given)
                        if room.lastError == nil { onDone?(item.action) }
                    }
                }
            } message: { item in
                Text(item.action.confirmMessage)
            }
    }
}

/// "Not invited" after an invitation some addresses refused, each with its reason.
extension View {
    func roomInviteFailures(_ failures: Binding<[String: String]>) -> some View {
        alert(
            String(localized: "Rooms.invite.failed", defaultValue: "Not invited"),
            isPresented: Binding(get: { !failures.wrappedValue.isEmpty }, set: { if !$0 { failures.wrappedValue = [:] } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(failures.wrappedValue.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
        }
    }
}
