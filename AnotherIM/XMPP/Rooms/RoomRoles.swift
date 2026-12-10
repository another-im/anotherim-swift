import Foundation

/// The five ranks the screens show for XEP-0045's two dimensions
/// (GROUPCHATS-SPEC.md §3.4): an affiliation of owner or admin wins, else the
/// role decides; a member out of the room still reads as a participant.
enum RoomRank: Int, Comparable, Sendable, CaseIterable {
    case none = 0
    case visitor
    case participant
    case moderator
    case admin
    case owner

    init(affiliation: String, role: String) {
        switch affiliation.lowercased() {
        case "owner":
            self = .owner

        case "admin":
            self = .admin

        case "outcast":
            self = .none

        default:
            switch role.lowercased() {
            case "moderator": self = .moderator
            case "participant": self = .participant
            case "visitor": self = .visitor
            default: self = affiliation.lowercased() == "member" ? .participant : .none
            }
        }
    }

    static func < (lhs: RoomRank, rhs: RoomRank) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Who we are in a room, as the room told us.
struct RoomSelf: Equatable, Sendable {
    var nick: String = ""
    var role: String = ""
    var affiliation: String = ""
    var occupantID: String = ""

    var rank: RoomRank {
        RoomRank(affiliation: affiliation, role: role)
    }

    var isOwner: Bool { affiliation.lowercased() == "owner" }
    var isAdminOrOwner: Bool { ["owner", "admin"].contains(affiliation.lowercased()) }
    var isModerator: Bool { role.lowercased() == "moderator" }
    /// A role at all: we are in the room (or the room counts us as in it).
    var isPresent: Bool { !role.isEmpty && role.lowercased() != "none" }
}

/// What we may do in the room as a whole. Per-occupant actions come from
/// `Occupant.caps` (libtacky works them out from our role and affiliation);
/// these are the room-level ones the matrix of §3.4 grants by rank. A
/// refusal from the server is still shown: this only decides what is offered.
struct RoomAbilities: Equatable, Sendable {
    var canSend = false
    var canRequestVoice = false
    var canInvite = false
    var canChangeSubject = false
    var canModerateMessages = false
    /// a pin for everyone (https://ns.another.im/pin/0): libtacky's own rule, a moderator, an admin or an owner
    var canPinForEveryone = false
    var canAnswerVoiceRequests = false
    var canManageMembers = false
    var canSeeBanList = false
    var canSeeSubscribers = false
    var canConfigure = false
    var canSetAvatar = false
    var canDestroy = false
    var canAppointAdmins = false
    /// XEP-0317 hats made and given (RoomHats.swift): an admin or an owner, where the room says it has hats
    var canManageHats = false

    init() {}

    init(me: RoomSelf, info: TackyTypes.MucRoomInfo?) {
        let present = me.isPresent
        let role = me.role.lowercased()
        canSend = present && role != "visitor"
        canRequestVoice = present && role == "visitor"
        let adminOrOwner = me.isAdminOrOwner
        // An invite and a subject go through the room, so only from inside it.
        if adminOrOwner {
            canInvite = present
        } else if let allows = RoomInfoFlags.flag(info, ["muc#roominfo_allowinvites", "muc#roomconfig_allowinvites"]) {
            canInvite = present && allows
        } else {
            // Unsaid: a members-only room admits only whom its admins name.
            canInvite = present && !(info?.membersOnly ?? true)
        }
        let subjectFlag = RoomInfoFlags.flag(info, ["muc#roominfo_changesubject", "muc#roomconfig_changesubject"]) == true
        canChangeSubject = present && (adminOrOwner || me.isModerator || subjectFlag)
        canModerateMessages = me.isModerator && (info?.moderation ?? false)
        canPinForEveryone = present && (me.isModerator || adminOrOwner)
        canAnswerVoiceRequests = me.isModerator
        canManageMembers = adminOrOwner
        canSeeBanList = adminOrOwner
        canSeeSubscribers = adminOrOwner
        canConfigure = me.isOwner
        canSetAvatar = me.isOwner
        canDestroy = me.isOwner
        canAppointAdmins = me.isOwner
        canManageHats = adminOrOwner && info?.hats == true
    }
}

/// Booleans read off a room's `muc#roominfo` form (or the config fields some servers echo there).
enum RoomInfoFlags {
    static func value(_ info: TackyTypes.MucRoomInfo?, _ variables: [String]) -> String? {
        guard let fields = info?.form?.fields else { return nil }
        for variable in variables {
            if let field = fields.first(where: { ($0.var ?? $0.name) == variable }), let first = field.value.first {
                return first
            }
        }
        return nil
    }

    static func flag(_ info: TackyTypes.MucRoomInfo?, _ variables: [String]) -> Bool? {
        value(info, variables).map { ["1", "true"].contains($0.lowercased()) }
    }
}

/// What may be done to one occupant or member; what the occupant card lists.
enum OccupantAction: String, CaseIterable, Sendable {
    case kick
    case ban
    case grantVoice
    case revokeVoice
    case makeModerator
    case revokeModerator
    case grantMembership
    case revokeMembership
    case makeAdmin
    case makeOwner
    case removeAdmin

    /// Asks for confirmation (and offers a reason).
    var isDestructive: Bool {
        [.kick, .ban, .revokeMembership].contains(self)
    }

    /// The occupant's actions as the room grants them to us: `caps` for the
    /// role and affiliation changes it vouches for, our own affiliation for
    /// the owner-only appointments. Nothing on ourselves, and a ban only
    /// where the occupant's real JID is known (it is set on the JID).
    static func available(for occupant: TackyTypes.Occupant, me: RoomSelf) -> [OccupantAction] {
        guard occupant.nick != me.nick || me.nick.isEmpty else { return [] }
        let caps = occupant.caps
        let role = (occupant.role ?? "").lowercased()
        let affiliation = (occupant.affiliation ?? "").lowercased()
        let hasJID = !(occupant.jid ?? "").isEmpty
        var out: [OccupantAction] = []
        if caps.grantVoice, role == "visitor" { out.append(.grantVoice) }
        if caps.revokeVoice, role == "participant" { out.append(.revokeVoice) }
        if caps.makeModerator, role != "moderator" { out.append(.makeModerator) }
        if me.isAdminOrOwner, role == "moderator", !["owner", "admin"].contains(affiliation) { out.append(.revokeModerator) }
        if caps.grantMembership, hasJID, ["", "none"].contains(affiliation) { out.append(.grantMembership) }
        if caps.revokeMembership, hasJID, affiliation == "member" { out.append(.revokeMembership) }
        out += ownerAppointments(affiliation: affiliation, hasJID: hasJID, me: me)
        if caps.kick { out.append(.kick) }
        if caps.ban, hasJID { out.append(.ban) }
        return out
    }

    /// An offline member (`muc members`): only affiliation changes, by the matrix.
    static func available(forMember member: TackyTypes.MucMember, me: RoomSelf, myJID: String) -> [OccupantAction] {
        guard member.jid.lowercased() != myJID.lowercased() else { return [] }
        let affiliation = member.affiliation.lowercased()
        var out: [OccupantAction] = []
        if me.isAdminOrOwner, affiliation == "member" { out.append(.revokeMembership) }
        out += ownerAppointments(affiliation: affiliation, hasJID: true, me: me)
        // An admin may not ban an admin or the owner; the owner may ban an admin.
        if me.isOwner ? affiliation != "owner" : (me.isAdminOrOwner && !["owner", "admin"].contains(affiliation)) {
            out.append(.ban)
        }
        return out
    }

    private static func ownerAppointments(affiliation: String, hasJID: Bool, me: RoomSelf) -> [OccupantAction] {
        guard me.isOwner, hasJID else { return [] }
        var out: [OccupantAction] = []
        if affiliation != "admin", affiliation != "owner" { out.append(.makeAdmin) }
        if affiliation == "admin" { out.append(.removeAdmin) }
        if affiliation != "owner" { out.append(.makeOwner) }
        return out
    }

    /// The `muc role` / `muc affiliation` change, or `nil` for a kick (its own method).
    var change: (kind: Kind, value: String)? {
        switch self {
        case .kick: return nil
        case .ban: return (.affiliation, "outcast")
        case .grantVoice: return (.role, "participant")
        case .revokeVoice: return (.role, "visitor")
        case .makeModerator: return (.role, "moderator")
        case .revokeModerator: return (.role, "participant")
        case .grantMembership: return (.affiliation, "member")
        case .revokeMembership: return (.affiliation, "none")
        case .makeAdmin: return (.affiliation, "admin")
        case .makeOwner: return (.affiliation, "owner")
        case .removeAdmin: return (.affiliation, "member")
        }
    }

    enum Kind: Sendable {
        case role
        case affiliation
    }
}

/// The owner's guard rails: the room must keep an owner.
enum RoomOwnership {
    /// Whether `jid` is the only owner among `members` (unknown when the list is not loaded).
    static func isLastOwner(_ jid: String, members: [TackyTypes.MucMember]?) -> Bool {
        guard let members else { return false }
        let owners = members.filter { $0.affiliation.lowercased() == "owner" }.map { $0.jid.lowercased() }
        return owners == [jid.lowercased()]
    }
}
