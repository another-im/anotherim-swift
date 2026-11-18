import SwiftUI

// MARK: - A member's picture

/// A member's picture with their presence dot on its corner (anotherim-js
/// muc-details.ts `.pic.face`): their own avatar where the room shows who
/// they are, else letters keyed by the nick, as the chat draws authors.
/// The picture observes its own (account, JID) alone (`PeerAvatarView`):
/// every member observing the whole service redrew the list for each
/// picture that came in.
struct RoomMemberAvatar: View {
    /// Not observed (`PeerAvatarView`).
    let avatars: AvatarService
    let row: RoomPresentation.MemberRow
    /// The letters' key where the room hides the JID (`RoomAuthorsModel.letterKey`).
    let letterKey: BareJID?
    let owner: BareJID
    var size: SharedListRowIconSize = .small
    /// What the dot's ring is cut from: the row's background.
    var ring = Color(.secondarySystemGroupedBackground)

    var body: some View {
        picture
            .overlay(alignment: .bottomTrailing) {
                if let dot = RoomPeopleStyle.dotColor(row) {
                    Circle()
                        .fill(dot)
                        .frame(width: dotSize, height: dotSize)
                        .overlay(Circle().stroke(ring, lineWidth: 2))
                        .offset(x: 1, y: 1)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHidden(true)
    }

    private var dotSize: CGFloat {
        max(9, size.size * 0.28)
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

/// The colours of the people pages.
enum RoomPeopleStyle {
    /// A present occupant's dot (muc-details.ts `showTone`): yellow away,
    /// orange extended away, red busy, green otherwise; none for a member
    /// who is out.
    static func dotColor(_ row: RoomPresentation.MemberRow) -> Color? {
        guard row.occupant != nil else { return nil }
        switch row.show {
        case "away": return SharedStyle.Colors.Status.yellow
        case "xa": return SharedStyle.Colors.Status.orange
        case "dnd": return SharedStyle.Colors.Status.red
        case "chat": return SharedStyle.Colors.Status.greenLight
        default: return SharedStyle.Colors.Status.green
        }
    }

    /// The mark's colour: the owner's crown amber, a shield in the accent, the rest quiet.
    static func markColor(_ mark: RoomPeople.Mark) -> Color {
        switch mark {
        case .owner: return SharedStyle.Colors.Status.orange
        case .admin, .moderator: return SharedStyle.Colors.Elements.active
        case .participant, .visitor: return SharedStyle.Colors.Text.sub
        }
    }
}

// MARK: - A member's row

/// One member (muc-details.ts `#occupant`): the picture and its dot, the
/// nick in its XEP-0392 colour with "(you)" and the rank's mark, and under
/// it the real JID where the room gives it, else their own status, quoted.
/// A long nick gives way: "(you)" and the mark keep their size (the web's
/// `flex: none`), never cut to a stray bracket.
/// Drawn from values, not the room: a presence redraws the rows it changed.
struct RoomMemberRowView: View {
    let row: RoomPresentation.MemberRow
    let avatars: AvatarService
    let owner: BareJID
    /// The nick's colour, `#rrggbb`; `nil` until known.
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
        HStack(spacing: SharedStyle.Spacing.default) {
            RoomMemberAvatar(avatars: avatars, row: row, letterKey: letterKey, owner: owner)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: SharedStyle.Spacing.medium) {
                    Text(row.displayName)
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(color.flatMap(Color.init(hexString:)) ?? SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    if row.isSelf {
                        Text(String(localized: "Rooms.people.you", defaultValue: "(you)"))
                            .font(SharedStyle.Fonts.callout)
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
                }
            }
            Spacer(minLength: 0)
        }
        .opacity(isIgnored ? 0.5 : 1)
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
    /// What the row draws, for `.equatable()` (as `ChatListRow`).
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.avatars === rhs.avatars && lhs.owner == rhs.owner
            && lhs.color == rhs.color && lhs.letterKey == rhs.letterKey && lhs.isIgnored == rhs.isIgnored
    }
}

/// The rank's mark after a nick (muc-details.ts `.rank`): one box for the
/// crown, the shield and the figure alike, so the marks sit at one size.
struct RoomRankMark: View {
    let mark: RoomPeople.Mark

    var body: some View {
        Image(systemName: mark.systemImage)
            .font(SharedStyle.Fonts.caption)
            .fontWeight(.semibold)
            .foregroundStyle(RoomPeopleStyle.markColor(mark))
            .frame(width: SharedStyle.Fonts.element(16), height: SharedStyle.Fonts.element(16))
            .fixedSize()
            .accessibilityLabel(mark.label)
    }
}

/// Our nick in the group and our role and affiliation as chips
/// (muc-details.ts `#youCard`): on one line while they fit; else the nick
/// ellipsises on its own line and the chips, never squeezed, go under it.
struct RoomSelfLine: View {
    let nick: String
    let color: Color?
    let role: String
    let affiliation: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                name.fixedSize()
                chips
            }
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                name
                chips
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(nick)
            .font(SharedStyle.Fonts.callout.weight(.semibold))
            .foregroundStyle(color ?? SharedStyle.Colors.Text.main)
            .lineLimit(1)
    }

    private var chips: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            RoomChip(text: role)
            if let affiliation {
                RoomChip(text: affiliation, tint: SharedStyle.Colors.Elements.active)
            }
        }
    }
}

/// A section's heading on the members page: its mark, its words, its count in the accent.
struct RoomPeopleSectionHeader: View {
    let section: RoomPresentation.MemberSection
    let count: Int

    var body: some View {
        InfoSectionHeader(title: Self.title(section), systemImage: Self.systemImage(section), count: count)
    }

    static func title(_ section: RoomPresentation.MemberSection) -> String {
        switch section {
        case .owners: return String(localized: "Rooms.section.owners", defaultValue: "Owners")
        case .admins: return String(localized: "Rooms.section.admins", defaultValue: "Admins")
        case .moderators: return String(localized: "Rooms.section.moderators", defaultValue: "Moderators")
        case .participants: return String(localized: "Rooms.people.section.participants", defaultValue: "Participants")
        case .visitors: return String(localized: "Rooms.people.section.visitors", defaultValue: "Visitors")
        case .offline: return String(localized: "Rooms.section.offline", defaultValue: "Not here")
        case .ignored: return String(localized: "Rooms.people.section.ignored", defaultValue: "Ignored")
        }
    }

    /// muc-details.ts `SECTION_ICON`, with a crown for the owners and a moon for who is out.
    static func systemImage(_ section: RoomPresentation.MemberSection) -> String {
        switch section {
        case .owners: return "crown"
        case .admins, .moderators: return "shield"
        case .participants: return "person"
        case .visitors: return "eye"
        case .offline: return "moon.zzz"
        case .ignored: return "eye.slash"
        }
    }
}

/// A word in a capsule: a role or an affiliation (muc-details.ts `.chip`).
struct RoomChip: View {
    let text: String
    var tint = SharedStyle.Colors.Text.sub

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.caption)
            .fontWeight(.semibold)
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, SharedStyle.Spacing.halfBig)
            .padding(.vertical, 3)
            .background(SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Capsule())
            .fixedSize()
    }
}

// MARK: - A member's menu

extension OccupantAction {
    /// The menu's words (muc-details.ts `#occupantMenu`); an ellipsis where a confirmation follows.
    var title: String {
        switch self {
        case .kick: return String(localized: "Rooms.people.kick", defaultValue: "Kick…")
        case .ban: return String(localized: "Rooms.action.ban", defaultValue: "Ban…")
        case .grantVoice: return String(localized: "Rooms.people.grantVoice", defaultValue: "Grant voice")
        case .revokeVoice: return String(localized: "Rooms.people.revokeVoice", defaultValue: "Revoke voice")
        case .makeModerator: return String(localized: "Rooms.action.makeModerator", defaultValue: "Make moderator")
        case .revokeModerator: return String(localized: "Rooms.action.revokeModerator", defaultValue: "Remove moderator")
        case .grantMembership: return String(localized: "Rooms.people.grantMembership", defaultValue: "Grant membership")
        case .revokeMembership: return String(localized: "Rooms.people.revokeMembership.menu", defaultValue: "Revoke membership…")
        case .makeAdmin: return String(localized: "Rooms.action.makeAdmin", defaultValue: "Make admin")
        case .makeOwner: return String(localized: "Rooms.action.makeOwner", defaultValue: "Make owner")
        case .removeAdmin: return String(localized: "Rooms.action.removeAdmin", defaultValue: "Remove admin")
        }
    }

    var systemImage: String {
        switch self {
        case .kick: return "person.badge.minus"
        case .ban: return "nosign"
        case .grantVoice: return "mic"
        case .revokeVoice: return "mic.slash"
        case .makeModerator: return "shield"
        case .revokeModerator, .removeAdmin: return "shield.slash"
        case .grantMembership: return "person.badge.plus"
        case .revokeMembership: return "person.crop.circle.badge.minus"
        case .makeAdmin: return "shield.lefthalf.filled"
        case .makeOwner: return "crown"
        }
    }

    /// The confirmation's title, naming whom.
    func confirmTitle(_ name: String) -> String {
        switch self {
        case .kick: return String(localized: "Rooms.people.kick.title", defaultValue: "Kick \(name)")
        case .ban: return String(localized: "Rooms.people.ban.title", defaultValue: "Ban \(name)")
        default: return String(localized: "Rooms.people.revokeMembership", defaultValue: "Revoke membership")
        }
    }

    var confirmMessage: String {
        switch self {
        case .kick: return String(localized: "Rooms.people.kick.message", defaultValue: "Reason (optional). A kick only lasts until they walk back in.")
        case .ban: return String(localized: "Rooms.people.ban.message", defaultValue: "Reason (optional). A ban keeps them out until it is lifted.")
        default: return String(localized: "Rooms.action.revokeMembership.hint", defaultValue: "In a members-only group they will be put out.")
        }
    }

    var confirmButton: String {
        switch self {
        case .kick: return String(localized: "Rooms.people.kick.confirm", defaultValue: "Kick")
        case .ban: return String(localized: "Rooms.people.ban.confirm", defaultValue: "Ban")
        default: return String(localized: "Rooms.people.revokeMembership", defaultValue: "Revoke membership")
        }
    }
}

/// A member's menu, its entries grouped as muc-details.ts separates them:
/// writing to them, the moderation, the destructive moderation, the address.
struct RoomMemberMenuContent: View {
    let items: [RoomPeople.Item]
    let onSelect: (RoomPeople.Item) -> Void

    var body: some View {
        Section {
            ForEach(items.filter(Self.isTalk), id: \.self, content: button)
        }
        Section {
            ForEach(items.filter { Self.action($0).map { !$0.isDestructive } ?? false }, id: \.self, content: button)
        }
        Section {
            ForEach(items.filter { Self.action($0)?.isDestructive ?? false }, id: \.self, content: button)
        }
        Section {
            ForEach(items.filter(Self.isCopy), id: \.self, content: button)
        }
    }

    private func button(_ item: RoomPeople.Item) -> some View {
        let label = Self.label(item)
        let destructive = Self.action(item)?.isDestructive ?? false
        return Button(label.title, systemImage: label.systemImage, role: destructive ? .destructive : nil) {
            onSelect(item)
        }
    }

    static func label(_ item: RoomPeople.Item) -> (title: String, systemImage: String) {
        switch item {
        case .message: return (String(localized: "Rooms.people.message", defaultValue: "Private message"), "bubble.left")
        case .mention: return (String(localized: "Rooms.message.mention", defaultValue: "Mention"), "at")
        case .action(let action): return (action.title, action.systemImage)
        case .copyAddress: return (String(localized: "Rooms.people.copyAddress", defaultValue: "Copy address"), "document.on.document")
        }
    }

    private static func isTalk(_ item: RoomPeople.Item) -> Bool {
        switch item {
        case .message, .mention: return true
        default: return false
        }
    }

    private static func isCopy(_ item: RoomPeople.Item) -> Bool {
        if case .copyAddress = item { return true }
        return false
    }

    private static func action(_ item: RoomPeople.Item) -> OccupantAction? {
        if case .action(let action) = item { return action }
        return nil
    }
}

// MARK: - Confirming a kick, a ban, a membership taken away

/// A moderation waiting for its confirmation: what, on whom.
struct PendingOccupantAction: Identifiable, Equatable {
    let action: OccupantAction
    /// The occupant's nick; `""` for a member who is out.
    let nick: String
    /// Their bare JID, where known.
    let jid: String
    /// How the prompt names them.
    let name: String

    var id: String { "\(action.rawValue):\(nick):\(jid)" }
}

extension View {
    /// The prompt for a destructive moderation (muc-details.ts `#ask`):
    /// what it does, an optional reason, then the room is asked.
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
