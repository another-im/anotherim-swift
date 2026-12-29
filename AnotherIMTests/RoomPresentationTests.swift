import Foundation
import XCTest
@testable import AnotherIM

/// `RoomPresentation` (GROUPCHATS-SPEC.md §4, §5): the header line, the one
/// banner and its priority, the encryption texts, the member sections.
final class RoomPresentationTests: XCTestCase {
    private let roomJID = "room@conf.example"
    private let now = Date(timeIntervalSince1970: 10_000)

    private func occupant(_ nick: String, role: String = "participant", affiliation: String = "none", jid: String? = nil) -> TackyTypes.Occupant {
        var args: [String: JSONValue] = ["nick": .string(nick), "role": .string(role), "affiliation": .string(affiliation), "caps": [:]]
        if let jid { args["jid"] = .string(jid) }
        return TackyTypes.Occupant(fromWire: .object(args))
    }

    private func joined() -> RoomState {
        var state = RoomState(room: roomJID, account: "me@x")
        state.apply(.joined(room: roomJID, nick: "me"))
        state.apply(.presence(room: roomJID, occupant: occupant("me", jid: "me@x/r")))
        return state
    }

    private func status(enabled: Bool = true, eligible: Bool = true, list: String = "complete", reasons: [String] = [], members: [String] = ["a@x", "b@x"], unreachable: [TackyTypes.OmemoUnreachableMember] = []) -> TackyTypes.OmemoRoomStatus {
        let keys = members.map { TackyTypes.OmemoMemberKeys(attention: false, compromised: 0, guest: false, jid: $0, keys: 0, reason: "", trusted: 0, undecided: 0, untrusted: 0) }
        return TackyTypes.OmemoRoomStatus(attention: 0, channel: false, eligible: eligible, enabled: enabled, jid: roomJID, memberList: list, members: keys, offered: eligible || enabled, profile: "v2", reasons: reasons, unreachable: unreachable, unreachableSent: false)
    }

    // MARK: Header

    func testTypingLine() {
        XCTAssertNil(RoomPresentation.typingLine([]))
        XCTAssertEqual(RoomPresentation.typingLine(["Ann"]), "Ann is typing")
        XCTAssertEqual(RoomPresentation.typingLine(["Ann", "Ben"]), "Ann and Ben are typing")
        XCTAssertEqual(RoomPresentation.typingLine(["a", "b", "c"]), "3 people are typing")
    }

    func testSubtitlePriority() {
        var state = joined()
        state.apply(.presence(room: roomJID, occupant: occupant("ann")))
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "2 online")

        state.noteChatState(nick: "ann", state: "composing", now: now)
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: false), "ann is typing", "typing first")
        state.noteChatState(nick: "ann", state: "active", now: now)

        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: false), "Not connected")
        state.apply(.joining(room: roomJID))
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "Joining…")
        state.apply(.error(room: roomJID, text: "x"))
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "Not joined")
        state.apply(.bookmarkState(room: roomJID, state: "disconnected", reason: ""))
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "Not connected")
        state.apply(.bookmarkState(room: roomJID, state: "idle", reason: ""))
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "You are not in this group")
    }

    func testSubtitleCountsMembersInAMembersOnlyRoom() {
        var state = joined()
        var info = TackyTypes.MucRoomInfo(fromWire: ["jid": .string(roomJID), "fetched": true])
        info.membersOnly = true
        state.info = info
        state.members = [
            TackyTypes.MucMember(affiliation: "owner", jid: "me@x", nick: "me"),
            TackyTypes.MucMember(affiliation: "member", jid: "b@x", nick: "b"),
            TackyTypes.MucMember(affiliation: "member", jid: "c@x", nick: "c")
        ]
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "3 members, 1 online")
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true, short: true), "1 online")
        var kicked = state
        kicked.apply(.kicked(room: roomJID, nick: "me", actor: "", reason: ""))
        XCTAssertEqual(RoomPresentation.subtitle(kicked, now: now, isOnline: true), "You are not in this group")
    }

    func testSubtitleBeforeJoiningUsesTheRoomsCount() {
        var state = RoomState(room: roomJID, account: "me@x")
        var info = TackyTypes.MucRoomInfo(fromWire: ["jid": .string(roomJID), "fetched": true])
        info.occupants = 42
        state.info = info
        state.presence = .joined // as the row says, before the occupants are in
        XCTAssertEqual(RoomPresentation.subtitle(state, now: now, isOnline: true), "42 people")
    }

    // MARK: Banners

    func testBannerPriority() {
        var state = joined()
        XCTAssertNil(RoomPresentation.banner(state))
        state.apply(.subject(room: roomJID, nick: "", subject: "  Topic  "))
        XCTAssertEqual(RoomPresentation.banner(state), .subject("Topic"))
        XCTAssertNil(RoomPresentation.banner(state, showsSubject: false))
        state.apply(GroupCallEvent.changed(room: "c@conf", chat: roomJID, active: true, count: 2, joined: false))
        XCTAssertEqual(RoomPresentation.banner(state), .call(count: 2, joined: false))
        state.apply(.omemoStatus(room: roomJID, status: status()))
        state.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: false, reasons: ["anonymous"])))
        XCTAssertEqual(RoomPresentation.banner(state), .encryptionLost(reasons: ["anonymous"]))
        state.apply(.omemoStatus(room: roomJID, status: status(unreachable: [TackyTypes.OmemoUnreachableMember(jid: "b@x", reason: "no_devices")])))
        let unreachable = [TackyTypes.OmemoUnreachableMember(jid: "b@x", reason: "no_devices")]
        var held = state
        held.apply(.omemoStatus(room: roomJID, status: status(eligible: false, reasons: ["not_members_only"], unreachable: unreachable)))
        XCTAssertEqual(RoomPresentation.banner(held), .encryptionHeld, "above the members the last send left out")
        held.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: false, reasons: ["not_members_only"])))
        XCTAssertEqual(RoomPresentation.banner(held), .encryptionLost(reasons: ["not_members_only"]), "switched off")
        if case .notSent(let members)? = RoomPresentation.banner(state) { XCTAssertEqual(members.map(\.jid), ["b@x"]) } else { XCTFail("expected a notSent banner, got \(String(describing: RoomPresentation.banner(state)))") }
        state.apply(.error(room: roomJID, text: "forbidden"))
        if case .notSent? = RoomPresentation.banner(state) {} else { XCTFail("a refusal while we are in is a toast, not the join banner") }
        state.apply(.left(room: roomJID, nick: "me", involuntary: false, codes: []))
        state.apply(.error(room: roomJID, text: "forbidden"))
        XCTAssertEqual(state.joinFailure, .banned)
        state.apply(.kicked(room: roomJID, nick: "me", actor: "", reason: ""))
        XCTAssertEqual(RoomPresentation.banner(state), .exit(.kicked(actor: "", reason: "")))
    }

    func testAnEndedCallIsNoBanner() {
        var state = joined()
        state.apply(GroupCallEvent.changed(room: "c@conf", chat: roomJID, active: false, count: 0, joined: false))
        XCTAssertNil(RoomPresentation.banner(state))
    }

    func testUnreachableIgnoredWhileEncryptionIsOff() {
        var state = joined()
        state.apply(.omemoStatus(room: roomJID, status: status(enabled: false, unreachable: [TackyTypes.OmemoUnreachableMember(jid: "b@x", reason: "x")])))
        XCTAssertNil(RoomPresentation.banner(state))
    }

    func testExitMessages() {
        XCTAssertEqual(RoomPresentation.exitMessage(.kicked(actor: "", reason: "")), "You were removed from the group")
        XCTAssertEqual(RoomPresentation.exitMessage(.kicked(actor: "mod", reason: " spam ")), "mod removed you from the group. spam")
        XCTAssertEqual(RoomPresentation.exitMessage(.banned(actor: "mod", reason: "")), "mod banned you from the group")
        XCTAssertEqual(RoomPresentation.exitMessage(.destroyed(reason: "moved", altRoom: "")), "The group was deleted. moved")
        XCTAssertFalse(RoomPresentation.exitMessage(.membershipRevoked).isEmpty)
        XCTAssertFalse(RoomPresentation.exitMessage(.becameMembersOnly).isEmpty)
        XCTAssertFalse(RoomPresentation.exitMessage(.serviceShutdown).isEmpty)
    }

    // MARK: Encryption

    func testEncryptionIndicator() {
        XCTAssertEqual(RoomPresentation.encryptionIndicator(nil), .checking)
        XCTAssertEqual(RoomPresentation.encryptionIndicator(status(eligible: false, reasons: ["unknown"])), .checking)
        XCTAssertEqual(RoomPresentation.encryptionIndicator(status(enabled: false, eligible: false, reasons: ["not_members_only"])), .unavailable(reasons: ["not_members_only"]))
        XCTAssertEqual(RoomPresentation.encryptionIndicator(status(enabled: false)), .disabledByUser)
        XCTAssertEqual(RoomPresentation.encryptionIndicator(status()), .encrypted(partial: false))
        XCTAssertEqual(RoomPresentation.encryptionIndicator(status(list: "partial")), .encrypted(partial: true))
        XCTAssertEqual(RoomPresentation.encryptionIndicator(status(list: "")), .encrypted(partial: false))
    }

    func testARoomThatHasNotSaidWhatItIsIsNotCalledEncrypted() {
        XCTAssertEqual(RoomEncryptionScreen.title(status(eligible: false, reasons: ["unknown"])), "Checking encryption…")
        XCTAssertEqual(RoomEncryptionScreen.title(status()), "Encrypted with OMEMO")
    }

    func testAGroupThatCanNoLongerBeEncryptedSaysNothingIsSent() {
        let held = status(eligible: false, reasons: ["not_members_only"])
        XCTAssertTrue(held.isHeld)
        XCTAssertEqual(RoomPresentation.encryptionIndicator(held), .held(reasons: ["not_members_only"]))
        XCTAssertEqual(RoomEncryptionScreen.title(held), "This group can no longer be encrypted, so nothing is sent")
        XCTAssertEqual(RoomPresentation.encryptionSummary(held), "Anyone may join, so the readers are not known")
        XCTAssertTrue(OMEMOChatWords.turnOffMessage(held).contains("can’t be turned back on"))
        XCTAssertTrue(OMEMOChatWords.turnOffMessage(status()).contains("turn encryption back on"))

        var channel = held
        channel.channel = true
        for other in [channel, status(), status(eligible: false, reasons: ["unknown"]), status(enabled: false, eligible: false, reasons: ["anonymous"])] {
            XCTAssertFalse(other.isHeld)
        }
    }

    func testARoomInTheClearIsMarked() {
        func row(_ jid: String, _ encryption: String?, in room: String? = "team@mux.example") -> ChatEntry {
            ChatEntry(JSONValue.object([
                "jid": .string("\(jid)?join"), "kind": "muc", "groupchat": true,
                "mux_room": room.map(JSONValue.string) ?? .null, "mux_encryption": encryption.map(JSONValue.string) ?? .null
            ]))
        }
        let off = status(enabled: false)
        XCTAssertTrue(row("dev.team@mux.example", "none").isClear(omemo: nil), "before the room says anything")
        for encryption in ["omemo", "megolm", "unknown", "unsupported", nil] {
            XCTAssertFalse(row("dev.team@mux.example", encryption).isClear(omemo: off), encryption ?? "absent")
        }
        let lobby = row("team@mux.example", "none")
        XCTAssertTrue(lobby.isClear(omemo: off))
        XCTAssertFalse(lobby.isClear(omemo: status()), "we encrypt there all the same")
        XCTAssertFalse(lobby.isClear(omemo: nil))
        XCTAssertFalse(lobby.isClear(omemo: status(enabled: false, eligible: false, reasons: ["anonymous"])))
        XCTAssertFalse(row("room@conf.example", nil, in: nil).isClear(omemo: off))
    }

    func testEncryptionSummaryNamesTheCountAndTheReasons() {
        XCTAssertTrue(RoomPresentation.encryptionSummary(status()).contains("2 members"))
        XCTAssertTrue(RoomPresentation.encryptionSummary(status(list: "partial")).contains("member list is incomplete"))
        XCTAssertEqual(
            RoomPresentation.encryptionSummary(status(enabled: false, eligible: false, reasons: ["not_members_only", "gateway"])),
            "Not end-to-end encrypted. Its gateway reads the messages to pass them on"
        )
        let open = RoomPresentation.encryptionSummary(status(enabled: false, eligible: false, reasons: ["not_members_only", "anonymous", "weird"]))
        XCTAssertTrue(open.contains("Anyone may join"))
        XCTAssertTrue(open.contains("hides its members"))
        XCTAssertTrue(open.contains("weird"), "an unknown reason is shown as it came")
        XCTAssertFalse(RoomPresentation.encryptionSummary(nil).isEmpty)
        XCTAssertEqual(
            RoomPresentation.encryptionSummary(status(enabled: false, eligible: false, reasons: ["anonymous"])),
            "End-to-end encryption is not available. The group hides its members' addresses", "an invite-only one is not open"
        )
        XCTAssertEqual(
            RoomPresentation.encryptionSummary(status(enabled: false, eligible: false, reasons: ["anonymous", "clear_channel"])),
            "This channel was made without end-to-end encryption"
        )
        for list in ["presence", "pending", "none"] {
            XCTAssertFalse(RoomPresentation.memberListNote(list).isEmpty, list)
        }
        XCTAssertEqual(RoomPresentation.memberListNote("complete"), "")
    }

    func testNotSentLine() {
        let line = RoomPresentation.notSentLine(
            [TackyTypes.OmemoUnreachableMember(jid: "a@x", reason: "no_devices"), TackyTypes.OmemoUnreachableMember(jid: "b@x", reason: "zzz")],
            name: { $0 == "a@x" ? "Ann" : $0 }
        )
        XCTAssertTrue(line.hasPrefix("Not sent: it could not be encrypted for Ann (has no device"), line)
        XCTAssertTrue(line.contains("b@x (zzz)"))
        XCTAssertEqual(RoomPresentation.unreachableText("no_common_profile"), "uses an incompatible encryption version")
        XCTAssertEqual(RoomPresentation.unreachableText("no_usable_device"), "trust one of their keys")
        XCTAssertEqual(RoomPresentation.unreachableText("downgrade"), "a device stopped announcing OMEMO 2")
    }

    // MARK: Members

    func testMemberSections() {
        var state = joined()
        state.apply(.presence(room: roomJID, occupant: occupant("own", role: "moderator", affiliation: "owner", jid: "own@x/1")))
        state.apply(.presence(room: roomJID, occupant: occupant("adm", role: "moderator", affiliation: "admin", jid: "adm@x/1")))
        state.apply(.presence(room: roomJID, occupant: occupant("mod", role: "moderator", affiliation: "member")))
        state.apply(.presence(room: roomJID, occupant: occupant("Zed")))
        state.apply(.presence(room: roomJID, occupant: occupant("vis", role: "visitor")))
        state.members = [
            TackyTypes.MucMember(affiliation: "admin", jid: "adm@x", nick: "adm"),
            TackyTypes.MucMember(affiliation: "member", jid: "away@x", nick: nil)
        ]
        let sections = RoomPresentation.memberSections(state, query: "")
        XCTAssertEqual(sections.map(\.section), [.owners, .admins, .moderators, .participants, .visitors, .offline])
        XCTAssertEqual(sections[3].rows.map(\.nick), ["me", "Zed"], "case-insensitive order")
        XCTAssertEqual(sections[5].rows.map(\.displayName), ["away"], "a present admin is not listed twice; an unnamed one shows the localpart")
        XCTAssertTrue(sections[3].rows[0].isSelf)
        XCTAssertNotEqual(sections[3].rows[0].id, sections[5].rows[0].id)

        let found = RoomPresentation.memberSections(state, query: " AWAY ")
        XCTAssertEqual(found.map(\.section), [.offline])
        XCTAssertTrue(RoomPresentation.memberSections(state, query: "nobody").isEmpty)
    }

    // MARK: Notifications

    func testNotificationModes() {
        // A room's row: libtacky's `notify` with the mute's expiry applied.
        func mode(_ item: [String: JSONValue]) -> RoomPresentation.NotificationMode {
            var all: [String: JSONValue] = ["jid": "r@conf.example?join", "kind": "muc"]
            for (key, value) in item { all[key] = value }
            return RoomPresentation.NotificationMode(entry: ChatEntry(.object(all)))
        }
        XCTAssertEqual(mode([:]), .all)
        XCTAssertEqual(mode(["muted": "1", "notify": "mentions"]), .mentions, "a room's default is not a mute")
        XCTAssertEqual(mode(["muted": "1", "notify": "none"]), .none)
        XCTAssertEqual(mode(["muted": "1", "notify": "none", "muted_until": "2001-01-01T00:00:00Z"]), .all, "a lapsed mute")
    }
}

/// The chat list's rule for rows (GROUPCHATS-SPEC.md §5.1).
final class ChatListRuleTests: XCTestCase {
    func testAContactIsListedOnlyAsAConversation() {
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b"])), "a roster contact never written to")
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "last_activity": 5])))
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "draft": "hi"])))
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "draft": "  "])))
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(["jid": "me@b", "self": true])), "Saved messages")
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "autojoin": true])), "autojoin is a room's")
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": "a@b", "last_activity": 5, "closed": true])))
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(["jid": ""])))
    }

    func testARoomNeedsSomethingToIt() {
        let bare: [String: JSONValue] = ["jid": "r@c?join", "kind": "muc"]
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(.object(bare))), "a bookmark alone")
        for (key, value) in [("last_activity", JSONValue.number(5)), ("autojoin", .bool(true)), ("invited", .bool(true)),
            ("room_state", .string("joining")), ("room_state", .string("joined")), ("draft", .string("hi"))] {
            var args = bare
            args[key] = value
            XCTAssertTrue(RoomPresentation.isListed(ChatEntry(.object(args))), key)
        }
        var idle = bare
        idle["room_state"] = "idle"
        idle["draft"] = "   "
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(.object(idle))))
        var closed = bare
        closed["autojoin"] = true
        closed["closed"] = true
        XCTAssertFalse(RoomPresentation.isListed(ChatEntry(.object(closed))), "closed wins")
        var withHistory = bare
        withHistory["last_message"] = ["timestamp": 1, "content": ["type": "text", "body": "x"]]
        XCTAssertTrue(RoomPresentation.isListed(ChatEntry(.object(withHistory))))
    }
}
