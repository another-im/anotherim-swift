import Foundation
import XCTest
@testable import AnotherIM

/// The people and details pages' rules (`RoomPeople`, `RoomConfigLayout`,
/// after anotherim-js muc-details.ts and state/room-config.ts): the ignored
/// section, the marks and chips, what a member's menu offers to whom, the
/// settings' groups, and the autojoin switch's frames.
@MainActor
final class RoomPeopleTests: XCTestCase {
    private let roomJID = "hike@conf.example.org"
    private let all: [String: JSONValue] = ["kick": true, "ban": true, "grant_voice": true, "revoke_voice": true, "make_moderator": true, "grant_membership": true, "revoke_membership": true]

    private func occupant(_ nick: String, role: String = "participant", affiliation: String = "none", jid: String? = nil, caps: [String: JSONValue] = [:]) -> TackyTypes.Occupant {
        var args: [String: JSONValue] = ["nick": .string(nick), "role": .string(role), "affiliation": .string(affiliation), "caps": .object(caps)]
        if let jid { args["jid"] = .string(jid) }
        return TackyTypes.Occupant(fromWire: .object(args))
    }

    /// A joined room where we are `me` with the rank given, beside the occupants given.
    private func room(role: String = "moderator", affiliation: String = "owner", _ others: [TackyTypes.Occupant]) -> RoomState {
        var state = RoomState(room: roomJID, account: "me@x")
        state.apply(.joined(room: roomJID, nick: "me"))
        state.apply(.presence(room: roomJID, occupant: occupant("me", role: role, affiliation: affiliation, jid: "me@x/r")))
        for other in others {
            state.apply(.presence(room: roomJID, occupant: other))
        }
        state.me = RoomSelf(nick: "me", role: role, affiliation: affiliation)
        return state
    }

    private func row(_ state: RoomState, nick: String) throws -> RoomPresentation.MemberRow {
        try XCTUnwrap(RoomPresentation.memberSections(state, query: "").flatMap(\.rows).first { $0.nick == nick })
    }

    // MARK: Sections

    func testTheBlockedGoUnderIgnoredLast() {
        var state = room([occupant("spam", jid: "Spam@Bad.example/x"), occupant("ann", jid: "ann@x/1"), occupant("anon")])
        state.members = [TackyTypes.MucMember(affiliation: "member", jid: "gone@bad.example", nick: nil)]
        let sections = RoomPresentation.memberSections(state, query: "", ignored: RoomIgnored(room: roomJID, blocked: ["spam@bad.example", "gone@bad.example", "me@x"]))
        XCTAssertEqual(sections.map(\.section), [.owners, .participants, .ignored])
        XCTAssertEqual(sections.last?.rows.map(\.displayName), ["gone", "spam"], "present or out, by name")
        XCTAssertEqual(sections[0].rows.map(\.nick), ["me"], "we are never ignored")
        XCTAssertEqual(sections[1].rows.map(\.nick), ["ann", "anon"], "an occupant whose JID is hidden cannot be matched")
        XCTAssertEqual(RoomPresentation.memberSections(state, query: "spam", ignored: RoomIgnored(blocked: ["spam@bad.example"])).map(\.section), [.ignored])
    }

    func testSomeoneBlockedAsRoomAndNickOrHiddenIsIgnoredAndNotCounted() throws {
        var state = room([occupant("Bob"), occupant("bob"), occupant("ann", jid: "ann@x/1"), occupant("eve")])
        state.presence = .joined
        let eve = try XCTUnwrap(state.occupants["eve"])
        var ignored = RoomIgnored(room: roomJID, blocked: ["\(roomJID)/Bob", "ann@x", "me@x"])
        XCTAssertEqual(RoomPresentation.memberSections(state, query: "", ignored: ignored).last?.rows.map(\.nick), ["ann", "Bob"], "bob is someone else")
        XCTAssertEqual(RoomPresentation.subtitle(state, now: Date(), isOnline: true, ignored: ignored), "3 online")

        ignored.hidden = Set(ChatHiddenSenders.keys(room: roomJID, sender: .init(occupantID: eve.occupantId ?? "", nick: "eve")))
        XCTAssertTrue(ignored.contains(jid: "", nick: "eve", occupantID: eve.occupantId ?? ""))
        XCTAssertEqual(RoomPresentation.subtitle(state, now: Date(), isOnline: true, ignored: ignored), "2 online")
        XCTAssertEqual(RoomPresentation.subtitle(state, now: Date(), isOnline: true), "5 online")
    }

    // MARK: Marks and words

    func testMarksFollowTheRank() {
        XCTAssertEqual(RoomPeople.Mark(rank: .owner)?.systemImage, "crown")
        XCTAssertEqual(RoomPeople.Mark(rank: .admin)?.systemImage, "shield")
        XCTAssertEqual(RoomPeople.Mark(rank: .moderator)?.systemImage, "shield")
        XCTAssertEqual(RoomPeople.Mark(rank: .participant)?.systemImage, "person")
        XCTAssertEqual(RoomPeople.Mark(rank: .visitor)?.systemImage, "eye")
        XCTAssertNil(RoomPeople.Mark(rank: .none))
        XCTAssertEqual(RoomPeople.Mark(rank: .owner)?.label, "Owner")
        XCTAssertEqual(RoomPeople.Mark(rank: .visitor)?.label, "Visitor")
    }

    func testRoleAndAffiliationWords() {
        XCTAssertEqual(RoomPeople.roleLabel("Moderator"), "Moderator")
        XCTAssertEqual(RoomPeople.roleLabel("participant"), "Participant")
        XCTAssertEqual(RoomPeople.roleLabel("visitor"), "Visitor")
        XCTAssertEqual(RoomPeople.roleLabel(""), "No role")
        XCTAssertEqual(RoomPeople.affiliationLabel("owner"), "Owner")
        XCTAssertEqual(RoomPeople.affiliationLabel("member"), "Member")
        XCTAssertEqual(RoomPeople.affiliationLabel("outcast"), "Banned")
        XCTAssertNil(RoomPeople.affiliationLabel("none"))
        XCTAssertEqual(RoomPeople.filterCount(shown: 2, total: 14), "2 of 14")
    }

    func testEmptyLineSaysWhy() {
        XCTAssertEqual(RoomPeople.emptyText(room([]), filtering: true), "Nobody in this group matches that")
        XCTAssertEqual(RoomPeople.emptyText(RoomState(room: roomJID, account: "me@x"), filtering: false), "Join the group to see who is here")
        XCTAssertEqual(RoomPeople.emptyText(room([]), filtering: false), "Nobody is here yet")
    }

    func testEncryptionLine() {
        XCTAssertEqual(RoomPeople.encryptionLine(nil).text, "Checking…")
        func status(enabled: Bool, eligible: Bool) -> TackyTypes.OmemoRoomStatus {
            TackyTypes.OmemoRoomStatus(attention: 0, channel: false, eligible: eligible, enabled: enabled, jid: roomJID, memberList: "complete", members: [], offered: true, profile: "v2", reasons: eligible ? [] : ["not_members_only"], unreachable: [], unreachableSent: false)
        }
        XCTAssertEqual(RoomPeople.encryptionLine(status(enabled: true, eligible: true)).text, "Encrypted with OMEMO")
        XCTAssertFalse(RoomPeople.encryptionLine(status(enabled: true, eligible: true)).isOff)
        XCTAssertEqual(RoomPeople.encryptionLine(status(enabled: false, eligible: true)).text, "Not encrypted")
        XCTAssertTrue(RoomPeople.encryptionLine(status(enabled: false, eligible: false)).isOff)
        XCTAssertEqual(RoomPeople.encryptionLine(status(enabled: true, eligible: false)).text, "This group can no longer be encrypted, so nothing is sent. You can disable encryption and write without it")
        XCTAssertTrue(RoomPeople.encryptionLine(status(enabled: true, eligible: false)).isOff)
        XCTAssertTrue(RoomPeople.autojoinCaption(true).hasPrefix("Turning off"))
        XCTAssertTrue(RoomPeople.autojoinCaption(false).hasPrefix("Turning on"))
    }

    // MARK: A member's menu: who may do what to whom

    func testOwnerOnAMemberGetsEverythingDestructiveLast() throws {
        let state = room([occupant("lena", affiliation: "member", jid: "Lena@x/pc", caps: all)])
        let items = RoomPeople.menu(for: try row(state, nick: "lena"), in: state, canMention: true)
        XCTAssertEqual(items, [
            .privateMessage("lena"), .mention("lena"),
            .action(.revokeVoice), .action(.makeModerator), .action(.makeAdmin), .action(.makeOwner),
            .action(.revokeMembership), .action(.kick), .action(.ban),
            .copyAddress("lena@x")
        ])
    }

    func testOurOwnRowOnlyCopies() throws {
        let state = room([])
        XCTAssertEqual(RoomPeople.menu(for: try row(state, nick: "me"), in: state, canMention: true), [.copyAddress("me@x")])
    }

    func testAParticipantMayOnlyWriteAndMention() throws {
        let state = room(role: "participant", affiliation: "member", [occupant("boss", role: "moderator", affiliation: "owner", jid: "boss@x/1")])
        XCTAssertEqual(RoomPeople.menu(for: try row(state, nick: "boss"), in: state, canMention: true), [.privateMessage("boss"), .mention("boss"), .copyAddress("boss@x")])
        XCTAssertEqual(RoomPeople.menu(for: try row(state, nick: "boss"), in: state, canMention: false), [.privateMessage("boss"), .copyAddress("boss@x")], "no mention away from the chat")
    }

    func testAHiddenJIDLeavesOnlyWhatGoesByNick() throws {
        let state = room([occupant("anon", caps: all)])
        XCTAssertEqual(RoomPeople.menu(for: try row(state, nick: "anon"), in: state, canMention: true), [
            .privateMessage("anon"), .mention("anon"), .action(.revokeVoice), .action(.makeModerator), .action(.kick)
        ], "a private message through the room; no ban, membership or address without the real JID")
    }

    func testAnAdminOnTheOwnerHasNoModeration() throws {
        let state = room(affiliation: "admin", [occupant("boss", role: "moderator", affiliation: "owner", jid: "boss@x/1")])
        XCTAssertEqual(RoomPeople.actions(for: try row(state, nick: "boss"), in: state), [], "the caps libtacky stamps decide, and it stamps none on the owner")
    }

    func testAModeratorKicksAndVoicesByTheCaps() throws {
        let state = room(role: "moderator", affiliation: "member", [occupant("v", role: "visitor", jid: "v@x/1", caps: ["kick": true, "grant_voice": true])])
        XCTAssertEqual(RoomPeople.actions(for: try row(state, nick: "v"), in: state), [.grantVoice, .kick])
    }

    func testAMemberWhoIsOut() throws {
        var state = room([])
        state.members = [TackyTypes.MucMember(affiliation: "member", jid: "mira@x", nick: "Mira")]
        let mira = try XCTUnwrap(RoomPresentation.memberSections(state, query: "").flatMap(\.rows).first { $0.jid == "mira@x" })
        XCTAssertEqual(RoomPeople.menu(for: mira, in: state, canMention: true), [
            .action(.makeAdmin), .action(.makeOwner), .action(.revokeMembership), .action(.ban), .copyAddress("mira@x")
        ], "no private message or mention of someone who is not in")
        state.me = RoomSelf(nick: "me", role: "participant", affiliation: "member")
        XCTAssertEqual(RoomPeople.actions(for: mira, in: state), [])
    }

    // MARK: Settings

    private func field(_ variable: String, _ type: String, _ value: String = "") -> JSONValue {
        ["var": .string(variable), "type": .string(type), "value": [.string(value)]]
    }

    func testSettingsSplitIntoGroupsAndTheRest() {
        let form = DataForm([
            "type": "form",
            "fields": [
                field("FORM_TYPE", "hidden", "http://jabber.org/protocol/muc#roomconfig"),
                field("muc#roomconfig_roomdesc", "text-single"),
                field("muc#roomconfig_roomname", "text-single"),
                field("muc#roomconfig_moderated", "boolean", "1"),
                field("muc#roomconfig_membersonly", "text-single", "1"),
                field("muc#roomconfig_passwordprotectedroom", "boolean"),
                field("muc#roomconfig_roomsecret", "text-private"),
                field("muc#roomconfig_whois", "list-single", "anyone"),
                field("x-extra", "boolean")
            ]
        ])
        let split = RoomConfigLayout.split(form)
        XCTAssertEqual(split.common.map(\.field.variable), [
            "muc#roomconfig_roomname", "muc#roomconfig_roomdesc", "muc#roomconfig_passwordprotectedroom",
            "muc#roomconfig_moderated", "muc#roomconfig_whois"
        ], "the spec's order; an older spelling of moderated")
        XCTAssertEqual(split.common.map(\.spec.group), [.about, .about, .access, .inside, .inside])
        XCTAssertEqual(split.rest.map(\.variable), ["FORM_TYPE", "muc#roomconfig_membersonly", "x-extra"], "a field of the wrong type and the server's own stay with the rest; the password goes with its switch")
    }

    func testThePasswordStaysWithTheRestWithoutItsSwitch() {
        let form = DataForm(["type": "form", "fields": [field("muc#roomconfig_roomsecret", "text-private")]])
        XCTAssertEqual(RoomConfigLayout.split(form).rest.map(\.variable), ["muc#roomconfig_roomsecret"])
    }

    func testOptionWords() {
        XCTAssertEqual(RoomConfigLayout.optionLabel(variable: "muc#roomconfig_whois", option: DataFormOption(label: "moderators only", value: "moderators")), "Moderators")
        XCTAssertEqual(RoomConfigLayout.optionLabel(variable: "muc#roomconfig_whois", option: DataFormOption(label: "anyone", value: "anyone")), "Everyone")
        XCTAssertEqual(RoomConfigLayout.optionLabel(variable: "muc#roomconfig_maxusers", option: DataFormOption(label: "", value: "50")), "50")
        XCTAssertEqual(RoomConfigLayout.optionLabel(variable: "x", option: DataFormOption(label: "Nobody", value: "none")), "Nobody")
    }

    // MARK: Join automatically: the frames

    func testAutojoinSwitchSendsTheBookmarkFrames() async throws {
        let (runtime, transport) = try await makeRuntime()
        let api = await runtime.api
        transport.answerRequests { _ in "" }
        let environment = RoomEnvironment(api: { api }, runtime: { runtime }, audio: { nil }, log: { _, _, _, _ in })
        let model = RoomViewModel(environment: environment, owner: try BareJID("me@x"), room: try BareJID(roomJID))

        await model.setAutojoin(true)
        await waitUntil { transport.last("bookmarks", "item") != nil }
        let item = try XCTUnwrap(transport.last("bookmarks", "item"))
        XCTAssertEqual(item.args["acc"], "me@x")
        XCTAssertEqual(item.args["jid"], .string(roomJID))
        XCTAssertEqual(item.args["autojoin"], 1, "the wire's boolean")

        await model.setAutojoin(false)
        await waitUntil { transport.last("bookmarks", "leave") != nil }
        let leave = try XCTUnwrap(transport.last("bookmarks", "leave"))
        XCTAssertEqual(leave.args["acc"], "me@x")
        XCTAssertEqual(leave.args["jid"], .string(roomJID))
    }
}
