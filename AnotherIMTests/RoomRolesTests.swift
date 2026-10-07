import Foundation
import XCTest
@testable import AnotherIM

/// `RoomRank`, `RoomAbilities`, `OccupantAction` (GROUPCHATS-SPEC.md §3.4):
/// the matrix of who may do what, and the caps gating per occupant.
final class RoomRolesTests: XCTestCase {
    // MARK: Ranks

    func testRankPrefersTheAffiliationThenTheRole() {
        XCTAssertEqual(RoomRank(affiliation: "owner", role: "visitor"), .owner)
        XCTAssertEqual(RoomRank(affiliation: "ADMIN", role: "participant"), .admin)
        XCTAssertEqual(RoomRank(affiliation: "member", role: "moderator"), .moderator)
        XCTAssertEqual(RoomRank(affiliation: "none", role: "participant"), .participant)
        XCTAssertEqual(RoomRank(affiliation: "member", role: ""), .participant, "a member out of the room")
        XCTAssertEqual(RoomRank(affiliation: "", role: "visitor"), .visitor)
        XCTAssertEqual(RoomRank(affiliation: "outcast", role: "participant"), .none)
        XCTAssertEqual(RoomRank(affiliation: "", role: ""), .none)
        XCTAssertEqual(RoomRank.allCases.sorted(), [.none, .visitor, .participant, .moderator, .admin, .owner])
    }

    // MARK: Room-level abilities (the matrix)

    private func info(membersOnly: Bool = true, moderation: Bool = true, form: [(String, String)] = []) -> TackyTypes.MucRoomInfo {
        var info = TackyTypes.MucRoomInfo(fromWire: ["jid": "room@conf.example", "fetched": true])
        info.membersOnly = membersOnly
        info.moderation = moderation
        if !form.isEmpty {
            info.form = TackyTypes.DataForm(fromWire: [
                "fields": .array(form.map { ["var": .string($0.0), "type": "boolean", "value": [.string($0.1)]] })
            ])
        }
        return info
    }

    func testOwnerMayDoEverything() {
        let abilities = RoomAbilities(me: RoomSelf(nick: "o", role: "moderator", affiliation: "owner"), info: info())
        XCTAssertTrue(abilities.canSend)
        XCTAssertTrue(abilities.canInvite)
        XCTAssertTrue(abilities.canChangeSubject)
        XCTAssertTrue(abilities.canModerateMessages)
        XCTAssertTrue(abilities.canAnswerVoiceRequests)
        XCTAssertTrue(abilities.canManageMembers)
        XCTAssertTrue(abilities.canSeeBanList)
        XCTAssertTrue(abilities.canSeeSubscribers)
        XCTAssertTrue(abilities.canConfigure)
        XCTAssertTrue(abilities.canSetAvatar)
        XCTAssertTrue(abilities.canDestroy)
        XCTAssertTrue(abilities.canAppointAdmins)
        XCTAssertFalse(abilities.canRequestVoice)
    }

    func testAdminManagesMembersButNotTheRoom() {
        let abilities = RoomAbilities(me: RoomSelf(nick: "a", role: "moderator", affiliation: "admin"), info: info())
        XCTAssertTrue(abilities.canManageMembers)
        XCTAssertTrue(abilities.canInvite)
        XCTAssertFalse(abilities.canConfigure)
        XCTAssertFalse(abilities.canDestroy)
        XCTAssertFalse(abilities.canSetAvatar)
        XCTAssertFalse(abilities.canAppointAdmins)
    }

    func testModeratorModeratesOnlyWhereTheRoomSupportsIt() {
        let me = RoomSelf(nick: "m", role: "moderator", affiliation: "member")
        XCTAssertTrue(RoomAbilities(me: me, info: info(moderation: true)).canModerateMessages)
        XCTAssertFalse(RoomAbilities(me: me, info: info(moderation: false)).canModerateMessages)
        XCTAssertFalse(RoomAbilities(me: me, info: nil).canModerateMessages, "unknown room: not offered")
        XCTAssertTrue(RoomAbilities(me: me, info: info()).canChangeSubject)
        XCTAssertFalse(RoomAbilities(me: me, info: info()).canManageMembers)
        XCTAssertFalse(RoomAbilities(me: me, info: info()).canInvite, "members-only, allowinvites unsaid")
    }

    func testParticipantDependsOnTheRoomsFlags() {
        let me = RoomSelf(nick: "p", role: "participant", affiliation: "member")
        let closed = RoomAbilities(me: me, info: info(membersOnly: true))
        XCTAssertTrue(closed.canSend)
        XCTAssertFalse(closed.canInvite)
        XCTAssertFalse(closed.canChangeSubject)
        XCTAssertFalse(closed.canModerateMessages)

        let open = RoomAbilities(me: me, info: info(membersOnly: false))
        XCTAssertTrue(open.canInvite, "an open room: anyone may bring someone")

        let flagged = RoomAbilities(me: me, info: info(form: [("muc#roominfo_changesubject", "1"), ("muc#roomconfig_allowinvites", "true")]))
        XCTAssertTrue(flagged.canChangeSubject)
        XCTAssertTrue(flagged.canInvite)

        let refused = RoomAbilities(me: me, info: info(membersOnly: false, form: [("muc#roominfo_allowinvites", "0")]))
        XCTAssertFalse(refused.canInvite, "the room's own word wins over the guess")
    }

    func testVisitorMayOnlyAskForVoice() {
        let abilities = RoomAbilities(me: RoomSelf(nick: "v", role: "visitor", affiliation: "none"), info: info(membersOnly: false))
        XCTAssertFalse(abilities.canSend)
        XCTAssertTrue(abilities.canRequestVoice)
        XCTAssertTrue(abilities.canInvite, "an open room")
    }

    func testOutOfTheRoomNothingGoesThroughIt() {
        let owner = RoomAbilities(me: RoomSelf(nick: "", role: "", affiliation: "owner"), info: info())
        XCTAssertFalse(owner.canSend)
        XCTAssertFalse(owner.canInvite)
        XCTAssertFalse(owner.canChangeSubject)
        XCTAssertFalse(owner.canRequestVoice)
        XCTAssertTrue(owner.canConfigure, "the owner form is an IQ, not through presence")
        let none = RoomAbilities(me: RoomSelf(nick: "x", role: "none", affiliation: ""), info: info())
        XCTAssertFalse(none.canSend)
    }

    // MARK: Occupant actions

    private func occupant(_ nick: String, role: String, affiliation: String, jid: String? = "x@example.org/r", caps: [String: Bool] = [:]) -> TackyTypes.Occupant {
        var wire: [String: JSONValue] = [:]
        for (key, value) in caps { wire[key] = .bool(value) }
        var args: [String: JSONValue] = ["nick": .string(nick), "role": .string(role), "affiliation": .string(affiliation), "caps": .object(wire)]
        if let jid { args["jid"] = .string(jid) }
        return TackyTypes.Occupant(fromWire: .object(args))
    }

    func testActionsFollowTheCaps() {
        let me = RoomSelf(nick: "mod", role: "moderator", affiliation: "member")
        let all = ["kick": true, "ban": true, "grant_voice": true, "revoke_voice": true, "make_moderator": true, "grant_membership": true, "revoke_membership": true]
        let visitor = occupant("v", role: "visitor", affiliation: "none", caps: all)
        XCTAssertEqual(OccupantAction.available(for: visitor, me: me), [.grantVoice, .makeModerator, .grantMembership, .kick, .ban])
        let member = occupant("m", role: "participant", affiliation: "member", caps: all)
        XCTAssertEqual(OccupantAction.available(for: member, me: me), [.revokeVoice, .makeModerator, .revokeMembership, .kick, .ban])
        XCTAssertEqual(OccupantAction.available(for: occupant("n", role: "participant", affiliation: "none"), me: me), [], "no caps, nothing")
    }

    func testNothingOnOurselvesAndNoBanWithoutAJID() {
        let me = RoomSelf(nick: "me", role: "moderator", affiliation: "owner")
        XCTAssertEqual(OccupantAction.available(for: occupant("me", role: "moderator", affiliation: "owner", caps: ["kick": true]), me: me), [])
        let hidden = occupant("h", role: "participant", affiliation: "none", jid: nil, caps: ["kick": true, "ban": true, "grant_membership": true])
        XCTAssertEqual(OccupantAction.available(for: hidden, me: me), [.kick], "ban and membership are set on a JID the room hides")
    }

    func testOwnerAppointsAndDemotes() {
        let me = RoomSelf(nick: "me", role: "moderator", affiliation: "owner")
        let admin = occupant("a", role: "moderator", affiliation: "admin")
        XCTAssertEqual(OccupantAction.available(for: admin, me: me), [.removeAdmin, .makeOwner])
        let moderator = occupant("m", role: "moderator", affiliation: "member")
        XCTAssertEqual(OccupantAction.available(for: moderator, me: me), [.revokeModerator, .makeAdmin, .makeOwner])
        let adminMe = RoomSelf(nick: "me", role: "moderator", affiliation: "admin")
        XCTAssertEqual(OccupantAction.available(for: moderator, me: adminMe), [.revokeModerator], "only the owner appoints")
    }

    func testOfflineMemberActions() {
        let owner = RoomSelf(nick: "me", role: "moderator", affiliation: "owner")
        let admin = RoomSelf(nick: "me", role: "moderator", affiliation: "admin")
        let member = TackyTypes.MucMember(affiliation: "member", jid: "Bob@Example.org", nick: "bob")
        let anAdmin = TackyTypes.MucMember(affiliation: "admin", jid: "ad@example.org", nick: nil)
        let anOwner = TackyTypes.MucMember(affiliation: "owner", jid: "own@example.org", nick: nil)
        XCTAssertEqual(OccupantAction.available(forMember: member, me: owner, myJID: "me@example.org"), [.revokeMembership, .makeAdmin, .makeOwner, .ban])
        XCTAssertEqual(OccupantAction.available(forMember: member, me: admin, myJID: "me@example.org"), [.revokeMembership, .ban])
        XCTAssertEqual(OccupantAction.available(forMember: anAdmin, me: admin, myJID: "me@example.org"), [], "an admin may not touch an admin")
        XCTAssertEqual(OccupantAction.available(forMember: anAdmin, me: owner, myJID: "me@example.org"), [.removeAdmin, .makeOwner, .ban])
        XCTAssertEqual(OccupantAction.available(forMember: anOwner, me: owner, myJID: "me@example.org"), [], "owners are not banned or demoted from the list")
        XCTAssertEqual(OccupantAction.available(forMember: member, me: owner, myJID: "BOB@example.org"), [], "ourselves")
        XCTAssertEqual(OccupantAction.available(forMember: member, me: RoomSelf(nick: "p", role: "participant", affiliation: "member"), myJID: "x@y"), [])
    }

    func testChangesNameTheWireWords() {
        XCTAssertNil(OccupantAction.kick.change)
        XCTAssertEqual(OccupantAction.ban.change?.value, "outcast")
        XCTAssertEqual(OccupantAction.grantVoice.change?.value, "participant")
        XCTAssertEqual(OccupantAction.revokeVoice.change?.value, "visitor")
        XCTAssertEqual(OccupantAction.makeModerator.change?.value, "moderator")
        XCTAssertEqual(OccupantAction.revokeModerator.change?.value, "participant")
        XCTAssertEqual(OccupantAction.grantMembership.change?.value, "member")
        XCTAssertEqual(OccupantAction.revokeMembership.change?.value, "none")
        XCTAssertEqual(OccupantAction.makeAdmin.change?.value, "admin")
        XCTAssertEqual(OccupantAction.makeOwner.change?.value, "owner")
        XCTAssertEqual(OccupantAction.removeAdmin.change?.value, "member")
        for action in OccupantAction.allCases {
            if let change = action.change {
                let isRole = ["participant", "visitor", "moderator"].contains(change.value) && [.grantVoice, .revokeVoice, .makeModerator, .revokeModerator].contains(action)
                XCTAssertEqual(change.kind == .role, isRole, "\(action)")
            }
        }
        XCTAssertEqual(OccupantAction.allCases.filter(\.isDestructive), [.kick, .ban, .revokeMembership])
    }

    func testLastOwner() {
        let members = [
            TackyTypes.MucMember(affiliation: "owner", jid: "me@example.org", nick: nil),
            TackyTypes.MucMember(affiliation: "admin", jid: "a@example.org", nick: nil)
        ]
        XCTAssertTrue(RoomOwnership.isLastOwner("ME@example.org", members: members))
        XCTAssertFalse(RoomOwnership.isLastOwner("a@example.org", members: members))
        XCTAssertFalse(RoomOwnership.isLastOwner("me@example.org", members: members + [TackyTypes.MucMember(affiliation: "OWNER", jid: "b@example.org", nick: nil)]))
        XCTAssertFalse(RoomOwnership.isLastOwner("me@example.org", members: nil), "unknown: no warning")
    }
}
