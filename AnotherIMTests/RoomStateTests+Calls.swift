import Foundation
import XCTest
@testable import AnotherIM

/// RoomState's group calls, typing, mentions, the room's info and its exits.
extension RoomStateTests {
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
}
