import Foundation

/// The words and choices of a group's people and details pages, after
/// anotherim-js views/muc-details.ts: the mark after a nick, the role and
/// affiliation chips, the members page's find count and empty line, and
/// what a member's menu offers. Worked out from a `RoomState` alone, so each
/// rule is tested without a view.
enum RoomPeople {
    // MARK: Marks and chips

    /// The mark after a nick (muc-details.ts `rankMark`): the owner's crown,
    /// an admin's or a moderator's shield, a participant's person, a
    /// visitor's eye; nothing for someone with no rank.
    enum Mark: Equatable, Sendable {
        case owner
        case admin
        case moderator
        case participant
        case visitor

        init?(rank: RoomRank) {
            switch rank {
            case .owner: self = .owner
            case .admin: self = .admin
            case .moderator: self = .moderator
            case .participant: self = .participant
            case .visitor: self = .visitor
            case .none: return nil
            }
        }

        var systemImage: String {
            switch self {
            case .owner: return "crown"
            case .admin, .moderator: return "shield"
            case .participant: return "person"
            case .visitor: return "eye"
            }
        }

        /// The word the mark stands for, for VoiceOver.
        var label: String {
            switch self {
            case .owner: return affiliationLabel("owner") ?? ""
            case .admin: return affiliationLabel("admin") ?? ""
            case .moderator: return roleLabel("moderator")
            case .participant: return roleLabel("participant")
            case .visitor: return roleLabel("visitor")
            }
        }
    }

    /// A role in the room's words (muc-details.ts `roleLabel`).
    static func roleLabel(_ role: String) -> String {
        switch role.lowercased() {
        case "moderator": return String(localized: "Rooms.rank.moderator", defaultValue: "Moderator")
        case "participant": return String(localized: "Rooms.people.role.participant", defaultValue: "Participant")
        case "visitor": return String(localized: "Rooms.people.role.visitor", defaultValue: "Visitor")
        default: return String(localized: "Rooms.people.role.none", defaultValue: "No role")
        }
    }

    /// An affiliation in the room's words (muc-details.ts `affiliationLabel`); `nil` for none.
    static func affiliationLabel(_ affiliation: String) -> String? {
        switch affiliation.lowercased() {
        case "owner": return String(localized: "Rooms.rank.owner", defaultValue: "Owner")
        case "admin": return String(localized: "Rooms.rank.admin", defaultValue: "Admin")
        case "member": return String(localized: "Rooms.people.affiliation.member", defaultValue: "Member")
        case "outcast": return String(localized: "Rooms.banned", defaultValue: "Banned")
        default: return nil
        }
    }

    // MARK: The members page

    /// "2 of 14" beside the find field while it filters.
    static func filterCount(shown: Int, total: Int) -> String {
        String(localized: "Rooms.people.filterCount", defaultValue: "\(shown) of \(total)")
    }

    /// Why the list is empty (muc-details.ts `#emptyText`): out of the room,
    /// nobody here yet, or nobody matching the filter.
    static func emptyText(_ state: RoomState, filtering: Bool) -> String {
        if filtering {
            return String(localized: "Rooms.people.empty.noMatch", defaultValue: "Nobody in this group matches that.")
        }
        if !state.me.isPresent, state.members?.isEmpty ?? true {
            return String(localized: "Rooms.people.empty.notJoined", defaultValue: "You are not in this group, so nobody is listed. Join it to see who is here.")
        }
        return String(localized: "Rooms.people.empty.nobody", defaultValue: "Nobody is here yet.")
    }

    // MARK: A member's menu

    /// One entry of a member's menu, in its order.
    enum Item: Hashable, Sendable {
        /// A 1:1 chat with their real JID.
        case message(String)
        /// "@nick" into the chat's field.
        case mention(String)
        case action(OccupantAction)
        case copyAddress(String)
    }

    /// What may be done to one row (muc-details.ts `#occupantMenu`): a
    /// private message and a mention for anyone but ourselves, then the
    /// moderation the room grants us on them (`OccupantAction`, from the
    /// caps libtacky stamped and our own affiliation), then their address.
    /// A mention only of someone in the room, and only where the page was
    /// opened from the chat (`canMention`); a private message only where the
    /// room shows who they really are (we write to their JID, not through
    /// the room).
    static func menu(for row: RoomPresentation.MemberRow, in state: RoomState, canMention: Bool) -> [Item] {
        var out: [Item] = []
        if !row.isSelf, !row.jid.isEmpty, row.jid != state.account.lowercased() {
            out.append(.message(row.jid))
        }
        if !row.isSelf, canMention, let occupant = row.occupant, !occupant.nick.isEmpty {
            out.append(.mention(occupant.nick))
        }
        out += actions(for: row, in: state).map(Item.action)
        if !row.jid.isEmpty {
            out.append(.copyAddress(row.jid))
        }
        return out
    }

    /// The moderation on one row: an occupant's by its caps, a member who is
    /// out by our affiliation alone. Destructive ones last, as a menu has them.
    static func actions(for row: RoomPresentation.MemberRow, in state: RoomState) -> [OccupantAction] {
        let all: [OccupantAction]
        if let occupant = row.occupant {
            all = OccupantAction.available(for: occupant, me: state.me)
        } else if let member = row.member {
            all = OccupantAction.available(forMember: member, me: state.me, myJID: state.account)
        } else {
            all = []
        }
        return all.filter { !$0.isDestructive } + all.filter(\.isDestructive)
    }

    /// Whether a row has a menu at all: anyone but ourselves has one, and
    /// our own row only for its address.
    static func hasMenu(_ row: RoomPresentation.MemberRow, in state: RoomState, canMention: Bool) -> Bool {
        !menu(for: row, in: state, canMention: canMention).isEmpty
    }

    // MARK: The details page

    /// The Encryption information row's second line (muc-details.ts
    /// `#encryptionRow`), and whether the padlock is open.
    static func encryptionLine(_ status: TackyTypes.OmemoRoomStatus?) -> (text: String, isOff: Bool) {
        switch RoomPresentation.encryptionIndicator(status) {
        case .checking:
            return (String(localized: "Rooms.people.encryption.checking", defaultValue: "Checking…"), false)

        case .encrypted:
            return (String(localized: "Rooms.people.encryption.on", defaultValue: "Encrypted with OMEMO"), false)

        case .disabledByUser:
            return (String(localized: "Rooms.people.encryption.off", defaultValue: "Not encrypted"), true)

        case .unavailable:
            return (String(localized: "Rooms.people.encryption.unavailable", defaultValue: "Not end-to-end encrypted: this group cannot use OMEMO"), true)
        }
    }

    /// The Join automatically switch's caption (muc-details.ts `#autojoinRow`).
    static func autojoinCaption(_ isOn: Bool) -> String {
        isOn
            ? String(localized: "Rooms.people.autojoin.on", defaultValue: "Bookmarked: joined whenever this account connects. Off leaves the group and keeps the bookmark.")
            : String(localized: "Rooms.people.autojoin.off", defaultValue: "Not joined on connect. On bookmarks the group and joins it now.")
    }
}
