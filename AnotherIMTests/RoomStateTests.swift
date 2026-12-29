import Foundation
import XCTest
@testable import AnotherIM

/// `RoomState` (GROUPCHATS-SPEC.md §2): the room folded from events, one
/// sequence per test the way the backend sends them.
final class RoomStateTests: XCTestCase {
    private let roomJID = "room@conf.example"
    private let me = "me@example.org"

    private func occupant(_ nick: String, role: String = "participant", affiliation: String = "none", jid: String? = nil) -> TackyTypes.Occupant {
        var args: [String: JSONValue] = ["nick": .string(nick), "role": .string(role), "affiliation": .string(affiliation), "caps": [:]]
        if let jid { args["jid"] = .string(jid) }
        return TackyTypes.Occupant(fromWire: .object(args))
    }

    private func joined(_ nick: String = "me", affiliation: String = "member", role: String = "participant") -> RoomState {
        var state = RoomState(room: roomJID, account: me)
        state.apply(.joining(room: roomJID))
        state.apply(.presence(room: roomJID, occupant: occupant(nick, role: role, affiliation: affiliation, jid: "\(me)/phone")))
        state.apply(.joined(room: roomJID, nick: nick))
        return state
    }

    func testJoinSequence() {
        var state = RoomState(room: "Room@Conf.example?join", account: "ME@example.org")
        XCTAssertEqual(state.room, roomJID)
        XCTAssertEqual(state.account, me)
        XCTAssertTrue(state.apply(.joining(room: roomJID)))
        XCTAssertEqual(state.presence, .joining)
        state.apply(.joined(room: roomJID, nick: "me"))
        XCTAssertEqual(state.presence, .joined)
        XCTAssertEqual(state.me.nick, "me")
        state.apply(.presence(room: roomJID, occupant: occupant("me", role: "moderator", affiliation: "owner")))
        XCTAssertEqual(state.me.role, "moderator")
        XCTAssertEqual(state.me.affiliation, "owner")
        XCTAssertTrue(state.abilities.canConfigure)
    }

    func testEventsOfAnotherRoomChangeNothing() {
        var state = joined()
        XCTAssertFalse(state.apply(.kicked(room: "other@conf.example", nick: "me", actor: "", reason: "")))
        XCTAssertEqual(state.presence, .joined)
        XCTAssertFalse(state.apply(GroupCallEvent.changed(room: "x@conf", chat: "y@conf", active: true, count: 2, joined: false)))
    }

    func testARepeatedEventReportsNoChange() {
        var state = joined()
        XCTAssertFalse(state.apply(.joined(room: roomJID, nick: "me")))
        XCTAssertFalse(state.apply(.presence(room: roomJID, occupant: occupant("me", affiliation: "member", jid: "\(me)/phone"))))
    }

    func testOccupantsComeGoAndRename() {
        var state = joined()
        state.apply(.presence(room: roomJID, occupant: occupant("ann")))
        state.apply(.presence(room: roomJID, occupant: occupant("bob", role: "moderator")))
        XCTAssertEqual(state.sortedOccupants.map(\.nick), ["bob", "ann", "me"])
        state.noteChatState(nick: "ann", state: "composing", now: Date(timeIntervalSince1970: 100))
        state.apply(.nickChanged(room: roomJID, old: "ann", new: "anna", isSelf: false))
        XCTAssertNil(state.occupants["ann"])
        XCTAssertEqual(state.occupants["anna"]?.nick, "anna")
        XCTAssertEqual(state.typingNicks(now: Date(timeIntervalSince1970: 101)), ["anna"], "typing follows the nick")
        state.apply(.unavailable(room: roomJID, nick: "anna", codes: [], reason: ""))
        XCTAssertNil(state.occupants["anna"])
        XCTAssertTrue(state.typing.isEmpty)
        XCTAssertEqual(state.presence, .joined, "someone else leaving is not us leaving")
    }

    func testOurOwnNickChange() {
        var state = joined()
        state.apply(.nickChanged(room: roomJID, old: "me", new: "me2", isSelf: true))
        XCTAssertEqual(state.me.nick, "me2")
        XCTAssertEqual(state.occupants["me2"]?.nick, "me2")
        var byOldNick = joined()
        byOldNick.apply(.nickChanged(room: roomJID, old: "me", new: "x", isSelf: false))
        XCTAssertEqual(byOldNick.me.nick, "x", "the old nick was ours even if `self` was not said")
        XCTAssertFalse(byOldNick.apply(.nickChanged(room: roomJID, old: "", new: "y", isSelf: false)), "an empty nick is ignored")
    }

    func testKickedOurselves() {
        var state = joined()
        state.apply(.presence(room: roomJID, occupant: occupant("ann")))
        state.apply(.voiceRequest(room: roomJID, nick: "v", from: ""))
        state.apply(.kicked(room: roomJID, nick: "me", actor: "mod", reason: "spam"))
        XCTAssertEqual(state.exit, .kicked(actor: "mod", reason: "spam"))
        XCTAssertEqual(state.presence, .idle)
        XCTAssertTrue(state.occupants.isEmpty)
        XCTAssertTrue(state.voiceRequests.isEmpty)
        XCTAssertFalse(state.me.isPresent)
        XCTAssertFalse(state.abilities.canSend)
        // The `Left` that follows does not overwrite the reason.
        state.apply(.left(room: roomJID, nick: "me", involuntary: true, codes: [307, 110]))
        XCTAssertEqual(state.exit, .kicked(actor: "mod", reason: "spam"))
        // A rejoin clears it.
        state.apply(.joined(room: roomJID, nick: "me"))
        XCTAssertNil(state.exit)
    }

    func testInvoluntaryLeaveReadsTheCodes() {
        for (codes, exit) in [([301], RoomExit.banned(actor: "", reason: "")), ([307], .kicked(actor: "", reason: "")),
            ([321], .membershipRevoked), ([322], .becameMembersOnly), ([332], .serviceShutdown)] {
            var state = joined()
            state.apply(.left(room: roomJID, nick: "me", involuntary: true, codes: codes))
            XCTAssertEqual(state.exit, exit, "\(codes)")
        }
        var unknown = joined()
        unknown.apply(.left(room: roomJID, nick: "me", involuntary: true, codes: [999]))
        XCTAssertNil(unknown.exit)
        XCTAssertEqual(unknown.presence, .idle)
        var voluntary = joined()
        voluntary.apply(.left(room: roomJID, nick: "me", involuntary: false, codes: [307]))
        XCTAssertNil(voluntary.exit, "we left on our own")
    }

    func testOurUnavailableWithStatus110IsUsLeaving() {
        var state = joined()
        state.apply(.unavailable(room: roomJID, nick: "me", codes: [110, 321], reason: ""))
        XCTAssertEqual(state.exit, .membershipRevoked)
        XCTAssertEqual(state.presence, .idle)
    }

    func testBannedSomeoneElseMarksTheListsStale() {
        var state = joined(affiliation: "admin", role: "moderator")
        state.members = []
        state.outcasts = []
        state.apply(.presence(room: roomJID, occupant: occupant("x")))
        state.apply(.banned(room: roomJID, nick: "x", actor: "me", reason: ""))
        XCTAssertNil(state.occupants["x"])
        XCTAssertEqual(state.stale, [.members, .outcasts])
        XCTAssertNil(state.exit)
    }

    func testAffiliationChangesKeepTheListsInStep() {
        var state = joined(affiliation: "owner", role: "moderator")
        state.members = [TackyTypes.MucMember(affiliation: "member", jid: "bob@x", nick: "bob")]
        state.outcasts = [RoomListItem(jid: "evil@x", affiliation: "outcast")]
        state.apply(.affiliationChanged(room: roomJID, target: "carol@x", affiliation: "admin"))
        XCTAssertEqual(state.members?.map(\.jid), ["bob@x", "carol@x"])
        state.apply(.affiliationChanged(room: roomJID, target: "bob@x", affiliation: "none"))
        XCTAssertEqual(state.members?.map(\.jid), ["carol@x"])
        state.apply(.affiliationChanged(room: roomJID, target: "carol@x", affiliation: "outcast"))
        XCTAssertEqual(state.members?.map(\.jid), [])
        XCTAssertEqual(state.outcasts?.map(\.jid).sorted(), ["carol@x", "evil@x"])
        state.apply(.affiliationChanged(room: roomJID, target: "evil@x", affiliation: "none"))
        XCTAssertEqual(state.outcasts?.map(\.jid), ["carol@x"])
    }

    func testOurAffiliationChangedWhileAway() {
        var state = RoomState(room: roomJID, account: me)
        state.apply(.affiliationChanged(room: roomJID, target: me, affiliation: "admin"))
        XCTAssertEqual(state.me.affiliation, "admin")
        XCTAssertNil(state.members, "an unloaded list stays unloaded")
    }

    func testAPresenceWithANewAffiliationUpdatesTheMemberList() {
        var state = joined(affiliation: "owner", role: "moderator")
        state.members = []
        state.apply(.presence(room: roomJID, occupant: occupant("dan", affiliation: "member", jid: "Dan@x/laptop")))
        XCTAssertEqual(state.members, [TackyTypes.MucMember(affiliation: "member", jid: "dan@x", nick: "dan")])
        state.apply(.presence(room: roomJID, occupant: occupant("dan", affiliation: "none", jid: "dan@x/laptop")))
        XCTAssertEqual(state.members, [])
    }

    func testSubjectIsNewsOnlyOnceKnown() {
        var state = joined()
        state.apply(.subject(room: roomJID, nick: "room", subject: "Welcome"))
        XCTAssertNil(state.notice, "the subject the join brings is not news")
        state.apply(.subject(room: roomJID, nick: "ann", subject: "Welcome"))
        XCTAssertNil(state.notice, "unchanged")
        state.apply(.subject(room: roomJID, nick: "ann", subject: "New topic"))
        XCTAssertEqual(state.notice, RoomNotice(id: 1, kind: .subjectChanged(by: "ann")))
        state.apply(.subject(room: roomJID, nick: "", subject: "Again"))
        XCTAssertEqual(state.notice?.id, 1, "the room itself changing it is no one's act")
        XCTAssertEqual(state.subject, "Again")
    }

    func testDestroyedAndDeclinedNotices() {
        var state = joined()
        state.apply(.decline(room: roomJID, from: "bob@x", reason: "busy"))
        state.apply(.decline(room: roomJID, from: "bob@x", reason: "busy"))
        XCTAssertEqual(state.notice, RoomNotice(id: 2, kind: .declined(from: "bob@x", reason: "busy")), "a repeat is a new toast")
        state.apply(.destroyed(room: roomJID, altRoom: "new@conf.example", reason: "moved"))
        XCTAssertEqual(state.exit, .destroyed(reason: "moved", altRoom: "new@conf.example"))
        XCTAssertEqual(state.bookmarked, false)
        XCTAssertEqual(state.presence, .idle)
    }

    func testVoiceRequestsAreUniqueAndResolved() {
        var state = joined(role: "moderator")
        state.apply(.voiceRequest(room: roomJID, nick: "v", from: "v@x"))
        state.apply(.voiceRequest(room: roomJID, nick: "v", from: "v@x"))
        XCTAssertEqual(state.voiceRequests.count, 1)
        state.apply(.nickChanged(room: roomJID, old: "v", new: "w", isSelf: false))
        XCTAssertEqual(state.voiceRequests.first?.nick, "w")
        XCTAssertEqual(state.voiceRequests.first?.from, "v@x")
        state.resolveVoiceRequest(nick: "w")
        XCTAssertTrue(state.voiceRequests.isEmpty)
    }

    func testBookmarkStateAndTheChatRow() {
        var state = RoomState(room: roomJID, account: me)
        state.apply(.bookmarkState(room: roomJID, state: "error", reason: "forbidden"))
        XCTAssertEqual(state.presence, .error("forbidden"))
        XCTAssertFalse(state.apply(.bookmarkState(room: roomJID, state: "weird", reason: "")), "an unknown word keeps the state")
        XCTAssertTrue(state.apply(entry: ChatEntry(["jid": "room@conf.example?join", "room_state": "joined"])))
        XCTAssertEqual(state.presence, .joined)
        XCTAssertFalse(state.apply(entry: ChatEntry(["jid": "room@conf.example?join", "room_state": "joined"])))
        XCTAssertFalse(state.apply(entry: ChatEntry(["jid": "room@conf.example?join"])), "no word, no change")
        state.apply(.bookmarkChanged(room: roomJID, action: "remove"))
        XCTAssertEqual(state.bookmarked, false)
        state.apply(.bookmarkChanged(room: roomJID, action: "add"))
        XCTAssertEqual(state.bookmarked, true)
    }

    func testSubscription() {
        var state = joined()
        state.apply(.subscribed(room: roomJID, nick: "me", events: []))
        XCTAssertEqual(state.subscription, "me")
        state.apply(.subscriptionChanged(room: roomJID))
        XCTAssertEqual(state.stale, [.subscription])
        state.apply(.unsubscribed(room: roomJID, reason: "kicked"))
        XCTAssertNil(state.subscription)
    }

    private func status(enabled: Bool, eligible: Bool, reasons: [String] = [], unreachable: [TackyTypes.OmemoUnreachableMember] = []) -> TackyTypes.OmemoRoomStatus {
        TackyTypes.OmemoRoomStatus(attention: 0, channel: false, eligible: eligible, enabled: enabled, jid: roomJID, memberList: "complete", members: [], offered: eligible || enabled, profile: "", reasons: reasons, unreachable: unreachable, unreachableSent: false)
    }

    func testEncryptionLostWhenAnEncryptedRoomOpensUp() {
        var state = joined()
        state.apply(.omemoStatus(room: roomJID, status: status(enabled: true, eligible: true)))
        XCTAssertNil(state.encryptionLost)
        state.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: false, reasons: ["not_members_only"])))
        XCTAssertEqual(state.encryptionLost, ["not_members_only"])
        state.apply(.omemoStatus(room: roomJID, status: status(enabled: true, eligible: true)))
        XCTAssertNil(state.encryptionLost)

        var neverEncrypted = joined()
        neverEncrypted.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: false, reasons: ["anonymous"])))
        XCTAssertNil(neverEncrypted.encryptionLost, "an open room was never encrypted: nothing lost")

        var switchedOff = joined()
        switchedOff.apply(.omemoStatus(room: roomJID, status: status(enabled: true, eligible: true)))
        switchedOff.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: true)))
        XCTAssertNil(switchedOff.encryptionLost, "the user's own switch is not a loss")
        switchedOff.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: false, reasons: ["not_members_only"])))
        XCTAssertEqual(switchedOff.encryptionLost, ["not_members_only"], "switched off by Save before the room said it is open")
        switchedOff.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: true)))
        XCTAssertNil(switchedOff.encryptionLost, "private again: it can be switched on")
    }

    func testALobbyThatWaitsForTheUsersWordIsHeld() {
        func row(_ choice: String) -> ChatEntry {
            ChatEntry(["jid": .string("\(roomJID)?join"), "kind": "muc", "groupchat": true, "mux_encryption": "none", "mux_lobby_choice": .string(choice)])
        }
        var told = status(enabled: true, eligible: false, reasons: ["anonymous"])
        told.channel = true
        for rowFirst in [true, false] {
            var state = joined()
            if rowFirst { XCTAssertTrue(state.apply(entry: row("required"))) }
            state.apply(.omemoStatus(room: roomJID, status: told))
            if !rowFirst {
                XCTAssertEqual(state.omemo?.isHeld, false, "a channel libtacky keeps encrypted")
                XCTAssertTrue(state.apply(entry: row("required")))
            }
            XCTAssertEqual(state.omemo?.isHeld, true)
            XCTAssertEqual(state.omemoStatus, told, "what libtacky said is kept")
            XCTAssertTrue(state.waitsForLobbyChoice)
            XCTAssertTrue(OMEMOChatWords.turnOffMessage(state.omemo, waitsForLobbyChoice: true).contains("Waiting messages"))
            XCTAssertEqual(RoomPresentation.banner(state), .encryptionHeld)
            XCTAssertEqual(RoomEncryptionScreen.title(state.omemo), RoomPresentation.heldLine)
            XCTAssertFalse(state.apply(entry: row("required")), "nothing new")

            XCTAssertTrue(state.apply(entry: row("")))
            state.apply(.omemoStatus(room: roomJID, status: status(enabled: false, eligible: false, reasons: ["anonymous"])))
            XCTAssertEqual(state.omemo?.isHeld, false)
            XCTAssertFalse(state.waitsForLobbyChoice)
            XCTAssertEqual(RoomPresentation.banner(state), .encryptionLost(reasons: ["anonymous"]))
        }
        var plain = joined()
        plain.apply(.omemoStatus(room: roomJID, status: status(enabled: true, eligible: false, reasons: ["anonymous"])))
        XCTAssertEqual(plain.omemo?.isHeld, true)
        XCTAssertFalse(plain.waitsForLobbyChoice, "a plain group: nothing waits, what is written fails")
        XCTAssertFalse(OMEMOChatWords.turnOffMessage(plain.omemo).contains("Waiting messages"))
        var asked = joined()
        asked.apply(.omemoStatus(room: roomJID, status: status(enabled: true, eligible: true)))
        XCTAssertTrue(asked.apply(entry: row("ask")))
        XCTAssertEqual(asked.lobbyChoice, "ask")
        XCTAssertEqual(asked.omemo?.isHeld, false, "we go on encrypting")
        XCTAssertNil(RoomPresentation.banner(asked))
    }

    func testUnreachableMembersMergeIntoTheStatus() {
        var state = joined()
        let blocked = [TackyTypes.OmemoUnreachableMember(jid: "b@x", reason: "no_devices")]
        XCTAssertFalse(state.apply(.omemoUnreachable(room: roomJID, members: blocked)), "no status yet: nothing to merge into")
        state.apply(.omemoStatus(room: roomJID, status: status(enabled: true, eligible: true)))
        state.apply(.omemoUnreachable(room: roomJID, members: blocked))
        XCTAssertEqual(state.omemo?.unreachable, blocked)
    }

    func testGroupCallFolding() {
        var state = joined()
        state.apply(GroupCallEvent.started(room: "call@conf", chat: roomJID))
        XCTAssertEqual(state.call.room, "call@conf")
        state.apply(GroupCallEvent.changed(room: "call@conf", chat: roomJID, active: true, count: 2, joined: false))
        XCTAssertEqual(state.call, RoomCallState(room: "call@conf", active: true, count: 2, joined: false))
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        XCTAssertTrue(state.call.joined)
        state.apply(GroupCallEvent.left(room: "call@conf", chat: roomJID, reason: "left"))
        XCTAssertFalse(state.call.joined)
        state.apply(GroupCallEvent.startFailed(chat: roomJID, reason: "offline"))
        XCTAssertEqual(state.notice?.kind, .callFailed(reason: "offline"))
        state.apply(GroupCallEvent.warning(room: roomJID, reason: "camera"))
        XCTAssertEqual(state.notice?.kind, .callWarning(reason: "camera"))
    }

    func testAHostedCallsEventsWithoutTheChatStillFold() {
        var state = joined()
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        XCTAssertTrue(state.apply(GroupCallEvent.left(room: "call@conf", chat: "", reason: "disconnected")))
        XCTAssertFalse(state.call.joined)
        XCTAssertTrue(state.apply(GroupCallEvent.warning(room: "call@conf", reason: "camera")))
        XCTAssertFalse(state.apply(GroupCallEvent.warning(room: "elsewhere@conf", reason: "x")), "another call")
    }
}

// MARK: - Typing, mentions and room info

extension RoomStateTests {
    func testTypingExpiresAndLeavesUsOut() {
        var state = joined()
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(state.noteChatState(nick: "ann", state: "composing", now: start))
        state.noteChatState(nick: "bob", state: "composing", now: start.addingTimeInterval(1))
        XCTAssertFalse(state.noteChatState(nick: "me", state: "composing", now: start), "our own")
        XCTAssertFalse(state.noteChatState(nick: "", state: "composing", now: start))
        XCTAssertEqual(state.typingNicks(now: start.addingTimeInterval(2)), ["ann", "bob"])
        XCTAssertEqual(state.typingNicks(now: start.addingTimeInterval(30.5)), ["bob"], "ann's composing went stale")
        state.noteChatState(nick: "bob", state: "paused", now: start.addingTimeInterval(3))
        XCTAssertEqual(state.typingNicks(now: start.addingTimeInterval(4)), ["ann"])
        XCTAssertFalse(state.noteChatState(nick: "zed", state: "active", now: start), "stopping what never started")
    }

    func testMentionCandidatesIncludeAbsentMembers() {
        var state = joined()
        state.apply(.presence(room: roomJID, occupant: occupant("ann", jid: "ann@x/1")))
        state.members = [
            TackyTypes.MucMember(affiliation: "member", jid: "ann@x", nick: "ann"),
            TackyTypes.MucMember(affiliation: "admin", jid: "cat@x", nick: "cat"),
            TackyTypes.MucMember(affiliation: "member", jid: "dog@x", nick: nil)
        ]
        let candidates = state.mentionCandidates
        XCTAssertEqual(Set(candidates.map(\.nick)), ["me", "ann", "cat"], "a member without a reserved nick cannot be named")
        XCTAssertEqual(candidates.first { $0.nick == "cat" }?.isPresent, false)
        XCTAssertEqual(candidates.first { $0.nick == "cat" }?.rank, .admin)
        XCTAssertEqual(candidates.first { $0.nick == "ann" }?.isPresent, true)
    }

    func testRoomInfoAndAbilitiesFollowTheRoom() {
        var state = joined(role: "moderator")
        var info = TackyTypes.MucRoomInfo(fromWire: ["jid": .string(roomJID), "fetched": true])
        info.moderation = true
        state.apply(.info(room: roomJID, info: info))
        XCTAssertTrue(state.abilities.canModerateMessages)
        state.apply(.kicked(room: roomJID, nick: "me", actor: "", reason: ""))
        XCTAssertFalse(state.abilities.canModerateMessages, "out of the room nothing is offered")
        XCTAssertFalse(state.apply(.configChanged(room: roomJID, codes: [104])))
        XCTAssertFalse(state.apply(.created(room: roomJID)))
        XCTAssertFalse(state.apply(.invite(room: roomJID, from: "a", reason: "")))
    }

    func testARefusalWhileInTheRoomIsNotAnExit() {
        var state = joined()
        state.apply(.error(room: roomJID, text: "conflict"))
        XCTAssertEqual(state.presence, .joined, "a refused nick change keeps us in")
        XCTAssertEqual(state.notice?.kind, .refused("conflict"))
        XCTAssertFalse(state.apply(.bookmarkState(room: roomJID, state: "error", reason: "conflict")))
        XCTAssertFalse(state.apply(entry: ChatEntry(["jid": "room@conf.example?join", "room_state": "error", "room_reason": "conflict"])))
        XCTAssertTrue(state.abilities.canSend)
    }

    func testATechnicalRemovalIsNoKick() {
        var state = joined()
        state.apply(.left(room: roomJID, nick: "me", involuntary: true, codes: [307, 333]))
        XCTAssertNil(state.exit, "the service lost us: nobody removed us, the bookmark rejoins")
        XCTAssertEqual(state.presence, .idle)
    }

    func testErrorState() {
        var state = RoomState(room: roomJID, account: me)
        state.apply(.error(room: roomJID, text: "not-authorized"))
        XCTAssertEqual(state.presence, .error("not-authorized"))
        state.apply(.bookmarkState(room: roomJID, state: "joined", reason: ""))
        XCTAssertEqual(state.presence, .joined)
    }

    // MARK: A big room

    /// Every presence of a join, its repeat on a reconnect and every leave,
    /// in a room whose member and ban lists are as big as the room: a join
    /// and a leave change it, a repeat does not; how long it took.
    private func burst(_ count: Int, file: StaticString = #filePath, line: UInt = #line) -> (took: Duration, state: RoomState) {
        var state = joined(affiliation: "owner", role: "moderator")
        state.members = (0 ..< count).map { TackyTypes.MucMember(affiliation: "member", jid: "Guest\($0)@x", nick: "guest\($0)") }
        state.outcasts = (0 ..< count).map { RoomListItem(jid: "bad\($0)@x", affiliation: "outcast") }
        let presences = (0 ..< count).map { occupant("guest\($0)", affiliation: "member", jid: "guest\($0)@x/pc") }
        var changes = 0
        let took = ContinuousClock().measure {
            for presence in presences where state.apply(.presence(room: roomJID, occupant: presence)) { changes += 1 }
            for presence in presences where state.apply(.presence(room: roomJID, occupant: presence)) { changes += 1 }
            for presence in presences where state.apply(.unavailable(room: roomJID, nick: presence.nick, codes: [], reason: "")) { changes += 1 }
        }
        XCTAssertEqual(changes, 2 * count, file: file, line: line)
        return (took, state)
    }

    func testABigRoomsPresencesCostTheSameEachHoweverBigTheRoom() {
        let small = burst(1000)
        let big = burst(4000)
        XCTAssertEqual(big.state.occupants.keys.sorted(), ["me"])
        XCTAssertEqual(big.state.members?.count, 4000)
        XCTAssertEqual(big.state.members?.first, TackyTypes.MucMember(affiliation: "member", jid: "guest0@x", nick: "guest0"))
        XCTAssertEqual(big.state.outcasts?.count, 4000)
        let tookBig = min(big.took, burst(4000).took)
        let tookSmall = min(small.took, burst(1000).took)
        print("presence bursts: 1000 in \(tookSmall), 4000 in \(tookBig)")
        // four times the room, about four times the work: per presence a pass over the room made it sixteen
        XCTAssertLessThan(tookBig, tookSmall * 8)
        XCTAssertLessThan(tookBig, .seconds(2))
    }

    func testAnUnchangedAffiliationChangesNothing() {
        var state = joined(affiliation: "owner", role: "moderator")
        state.members = [TackyTypes.MucMember(affiliation: "member", jid: "bob@x", nick: "bob")]
        state.outcasts = [RoomListItem(jid: "evil@x", affiliation: "outcast")]
        XCTAssertFalse(state.apply(.affiliationChanged(room: roomJID, target: "Bob@x", affiliation: "member")))
        XCTAssertFalse(state.apply(.affiliationChanged(room: roomJID, target: "nobody@x", affiliation: "none")))
        XCTAssertFalse(state.apply(.affiliationChanged(room: roomJID, target: "evil@x", affiliation: "outcast")))
        XCTAssertTrue(state.apply(.affiliationChanged(room: roomJID, target: "bob@x", affiliation: "admin")))
        XCTAssertEqual(state.members, [TackyTypes.MucMember(affiliation: "admin", jid: "bob@x", nick: "bob")])
        XCTAssertTrue(state.apply(.affiliationChanged(room: roomJID, target: "dan@x", affiliation: "member")))
        XCTAssertTrue(state.apply(.affiliationChanged(room: roomJID, target: "BOB@x", affiliation: "none")))
        XCTAssertEqual(state.members?.map(\.jid), ["dan@x"], "found by its address in any case after a removal")
        XCTAssertTrue(state.apply(.affiliationChanged(room: roomJID, target: "dan@x", affiliation: "none")))
        XCTAssertEqual(state.members, [])
    }
}
