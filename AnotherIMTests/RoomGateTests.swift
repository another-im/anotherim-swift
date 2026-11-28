import Foundation
import XCTest
@testable import AnotherIM

/// The gate over a room's composer and what feeds it, after anotherim-js
/// (state/chat-actions.ts `roomGate` and `joinFailure`, views/room-gate.ts,
/// state/destroyed-rooms.ts, state/muc-room.ts `inviteRefusalText`,
/// state/mentions.ts's "Everyone").
@MainActor
final class RoomGateTests: XCTestCase {
    private let roomJID = "room@conf.example"

    private func occupant(_ nick: String, role: String = "participant") -> TackyTypes.Occupant {
        TackyTypes.Occupant(fromWire: .object(["nick": .string(nick), "role": .string(role), "affiliation": "none", "caps": [:]]))
    }

    private func joined(role: String = "participant") -> RoomState {
        var state = RoomState(room: roomJID, account: "me@x")
        state.apply(.joined(room: roomJID, nick: "me"))
        state.apply(.presence(room: roomJID, occupant: occupant("me", role: role)))
        return state
    }

    private func gate(_ state: RoomState, autojoin: Bool = false, online: Bool = true, verifying: Bool = false) -> RoomPresentation.Gate? {
        RoomPresentation.gate(state, autojoin: autojoin, isOnline: online, verifying: verifying)
    }

    // MARK: Join refusals by condition

    func testTheConditionWordsTheRefusal() {
        XCTAssertEqual(RoomJoinError(condition: "registration-required", text: "whatever"), .membersOnly)
        XCTAssertEqual(RoomJoinError(condition: "not-authorized", text: ""), .passwordRequired)
        XCTAssertEqual(RoomJoinError(condition: "gone", text: ""), .gone)
        XCTAssertEqual(RoomJoinError(condition: "item-not-found", text: ""), .notFound)
        XCTAssertEqual(RoomJoinError(condition: "remote-server-timeout", text: ""), .timeout)
        XCTAssertEqual(RoomJoinError(condition: "", text: "Nickname is in use"), .nickConflict, "no condition: the words")
        XCTAssertEqual(RoomJoinError(condition: "undefined-condition", text: "Go away"), .other("Go away"), "an unknown one: the words")
    }

    func testAnotherNickIsOfferedWhereItMayGetIn() {
        XCTAssertTrue(RoomJoinError(condition: "conflict", text: "").offersNickChange)
        for condition in ["jid-malformed", "policy-violation", "not-acceptable"] {
            let error = RoomJoinError(condition: condition, text: "")
            XCTAssertTrue(error.offersNickChange, condition)
            XCTAssertEqual(error.message, "The group does not take this nickname")
        }
        XCTAssertEqual(RoomJoinError(condition: "policy-violation", text: "Nick too long").message, "Nick too long", "the room's words where it gave some")
        XCTAssertFalse(RoomJoinError(condition: "forbidden", text: "").offersNickChange)
    }

    /// libtacky 1.3.0-rc6: an MLS channel this app cannot use fails
    /// feature-not-implemented, which no nickname gets past (lane MC).
    func testAMissingFeatureIsNoNickProblem() {
        let error = RoomJoinError(condition: "feature-not-implemented", text: "")
        XCTAssertEqual(error, .unsupported)
        XCTAssertFalse(error.offersNickChange)
        XCTAssertFalse(error.isRetryable)
        XCTAssertEqual(error.message, "This app cannot join this group yet")
        XCTAssertEqual(RoomJoinError("feature-not-implemented"), .unsupported, "the condition as the words")
    }

    func testAnMlsChannelsRowSaysNoJoinFailure() {
        let refused = ChatEntry(["jid": "chan@mux.example", "groupchat": true, "room_state": "error", "room_error": "not-acceptable", "mux_mls": true])
        XCTAssertNil(RoomPresentation.rowStatusLine(refused), "its group is the way in, not a XEP-0045 join")
    }

    func testTheRowsConditionReachesTheState() {
        var state = RoomState(room: roomJID, account: "me@x")
        XCTAssertTrue(state.apply(entry: ChatEntry(["jid": "room@conf.example?join", "room_state": "error", "room_reason": "Conflict", "room_error": "conflict"])))
        XCTAssertEqual(state.joinFailure, .nickConflict)
        XCTAssertTrue(state.apply(entry: ChatEntry(["jid": "room@conf.example?join", "room_state": "error", "room_reason": "Conflict", "room_error": "jid-malformed"])), "the same words, another condition")
        XCTAssertEqual(state.joinFailure, .nickRefused("Conflict"))
        state.apply(.bookmarkState(room: roomJID, state: "error", reason: "Forbidden", error: "forbidden"))
        XCTAssertEqual(state.joinFailure, .banned)
        state.apply(.joined(room: roomJID, nick: "me"))
        XCTAssertNil(state.joinFailure)
    }

    // MARK: Destroyed and gone

    func testGoneMarksTheRoomEndedUnlessWeAreIn() {
        var state = RoomState(room: roomJID, account: "me@x")
        state.apply(.gone(room: roomJID))
        XCTAssertTrue(state.isDestroyed)
        XCTAssertEqual(state.exit, .destroyed(reason: "", altRoom: ""))

        var inside = joined()
        inside.apply(.gone(room: roomJID))
        XCTAssertNil(inside.exit, "a room we are in is not gone")
    }

    func testGoneAfterDestroyedKeepsTheNewRoom() {
        var state = joined()
        state.apply(.destroyed(room: roomJID, altRoom: "new@conf.example", reason: "moved"))
        state.apply(.gone(room: roomJID))
        XCTAssertEqual(state.exit, .destroyed(reason: "moved", altRoom: "new@conf.example"))
        state.apply(.joining(room: roomJID))
        XCTAssertFalse(state.isDestroyed, "on our way back in: the user's own join makes it anew")
    }

    func testTheRegistryKeepsEndsForTheSession() {
        let rooms = DestroyedRooms()
        rooms.apply(.destroyed(room: roomJID, altRoom: "new@conf.example", reason: "r"), account: "Me@X")
        rooms.apply(.gone(room: roomJID), account: "me@x")
        XCTAssertEqual(rooms.end(account: "me@x", room: "room@conf.example?join"), DestroyedRooms.End(altRoom: "new@conf.example", reason: "r"))
        XCTAssertNil(rooms.end(account: "other@x", room: roomJID), "per account")
        rooms.apply(.gone(room: "old@conf.example"), account: "me@x")
        XCTAssertEqual(rooms.end(account: "me@x", room: "old@conf.example"), DestroyedRooms.End(altRoom: "", reason: ""))
        rooms.apply(.joined(room: roomJID, nick: "me"), account: "me@x")
        XCTAssertNil(rooms.end(account: "me@x", room: roomJID), "joined again: made anew")
    }

    // MARK: The gate

    func testADestroyedRoomOffersRemoveEvenOffline() {
        var state = joined()
        state.apply(.destroyed(room: roomJID, altRoom: "", reason: "Bye."))
        let gate = gate(state, autojoin: true, online: false)
        XCTAssertEqual(gate?.kind, .destroyed(altRoom: ""))
        XCTAssertEqual(gate?.why, "This group was deleted. Bye.")
        XCTAssertEqual(RoomPresentation.subtitle(state, now: Date(), isOnline: false), "This group was deleted")
    }

    func testOfflineTheComposerStays() {
        var state = RoomState(room: roomJID, account: "me@x")
        state.apply(.bookmarkState(room: roomJID, state: "error", reason: "x", error: "forbidden"))
        XCTAssertNil(gate(state, online: false), "the account's sends wait; no room's business")
        XCTAssertEqual(gate(state)?.kind, .joinFailed(.banned))
        XCTAssertEqual(gate(state)?.why, "You are banned from this group")
    }

    func testAJoinHeldForItsCaptchaOffersVerify() {
        let state = RoomState(room: roomJID, account: "me@x")
        XCTAssertEqual(gate(state, verifying: true)?.kind, .verify)
        XCTAssertNil(gate(joined(), verifying: true), "in anyway")
    }

    func testIdleAutojoinVisitorAndJoined() {
        var state = RoomState(room: roomJID, account: "me@x")
        state.apply(.bookmarkState(room: roomJID, state: "idle", reason: ""))
        XCTAssertEqual(gate(state)?.kind, .notJoined)
        XCTAssertNil(gate(state, autojoin: true), "set to join: the composer stays")
        XCTAssertEqual(gate(joined(role: "visitor"))?.kind, .visitor)
        XCTAssertNil(gate(joined()))
        var kicked = joined()
        kicked.apply(.kicked(room: roomJID, nick: "me", actor: "", reason: ""))
        XCTAssertEqual(gate(kicked, autojoin: true)?.kind, .notJoined)
    }

    func testAfterAKickTheJoinsOwnWordComesFirst() {
        var kicked = joined()
        kicked.apply(.kicked(room: roomJID, nick: "me", actor: "", reason: ""))
        XCTAssertEqual(gate(kicked)?.kind, .notJoined)
        var rejoining = kicked
        rejoining.apply(.joining(room: roomJID))
        XCTAssertNil(gate(rejoining), "on its way back in: the composer")
        var refused = kicked
        refused.apply(.bookmarkState(room: roomJID, state: "error", reason: "x", error: "forbidden"))
        XCTAssertEqual(gate(refused)?.kind, .joinFailed(.banned), "why, and Try again -- not Join")
    }

    func testARoomThatDroppedOutIsGatedUnlessSetToJoin() {
        var state = joined()
        state.apply(.bookmarkState(room: roomJID, state: "disconnected", reason: ""))
        XCTAssertEqual(gate(state)?.kind, .notJoined, "as anotherim-js gates it")
        XCTAssertNil(gate(state, autojoin: true), "the connect rejoins it: no gate to come and go on every reconnect")
        XCTAssertNil(gate(state, online: false))
    }

    func testTheRowMenuSaysWhyARoomIsNotJoined() {
        let row = { (more: [String: JSONValue]) -> ChatEntry in
            var all: [String: JSONValue] = ["jid": "room@conf.example?join", "kind": "muc"]
            for (key, value) in more { all[key] = value }
            return ChatEntry(.object(all))
        }
        XCTAssertEqual(RoomPresentation.rowStatusLine(row(["room_state": "error", "room_error": "registration-required"])), "Join failed: This group is for members only")
        XCTAssertEqual(RoomPresentation.rowStatusLine(row(["room_state": "error"])), "Join failed")
        XCTAssertEqual(RoomPresentation.rowStatusLine(row(["room_state": "joining"])), "Joining…")
        XCTAssertNil(RoomPresentation.rowStatusLine(row(["room_state": "joined"])))
        XCTAssertNil(RoomPresentation.rowStatusLine(ChatEntry(["jid": "ann@x", "kind": "chat", "room_state": "error"])))
    }

    // MARK: Invitations refused

    func testARefusedInvitationIsANotice() {
        var state = joined()
        state.apply(.inviteFailed(room: roomJID, to: "bob@x", error: "forbidden", text: ""))
        XCTAssertEqual(state.notice?.kind, .inviteRefused(to: "bob@x", why: "This group does not let you invite people"))
        XCTAssertEqual(RoomState.inviteRefusalText(error: "not-allowed", text: "Invitations are not allowed"), "Invitations are not allowed")
        XCTAssertEqual(RoomState.inviteRefusalText(error: "jid-malformed", text: ""), "That address is not valid")
        XCTAssertEqual(RoomState.inviteRefusalText(error: "unknown", text: ""), "Refused")
    }

    func testTheNewEventsAreRead() {
        let gone = TackyEvent(module: "muc", name: "Gone", args: ["acc": "me@x", "jid": "Room@conf.example", "error": "gone"])
        XCTAssertEqual(RoomEvent.from(gone), .gone(room: roomJID))
        let failed = TackyEvent(module: "muc", name: "InviteFailed", args: ["acc": "me@x", "jid": .string(roomJID), "to": "bob@x", "error": "not-allowed", "text": "no"])
        XCTAssertEqual(RoomEvent.from(failed), .inviteFailed(room: roomJID, to: "bob@x", error: "not-allowed", text: "no"))
        let state = TackyEvent(module: "bookmarks", name: "RoomState", args: ["acc": "me@x", "jid": .string(roomJID), "state": "error", "reason": "r", "error": "conflict"])
        XCTAssertEqual(RoomEvent.from(state), .bookmarkState(room: roomJID, state: "error", reason: "r", error: "conflict"))
    }

    // MARK: Everyone

    func testAllNamesTheWholeRoom() {
        let mentions = RoomMentions.mentions(in: "@all hello @ann", room: roomJID, nicks: ["ann"], everyone: true)
        XCTAssertEqual(mentions.count, 2)
        XCTAssertEqual(mentions.first?.kind, .everyone)
        XCTAssertEqual(mentions.first?.uri, "xmpp:room@conf.example")
        XCTAssertEqual(mentions.first.map { [$0.begin, $0.end] }, [1, 4])
        XCTAssertNil(mentions.last?.kind)
        XCTAssertTrue(RoomMentions.mentions(in: "@all", room: roomJID, nicks: ["ann"]).isEmpty, "only when asked")
        XCTAssertEqual(RoomMentions.mentions(in: "@all", room: roomJID, nicks: ["all"], everyone: true).first?.kind, nil, "someone called all is that someone")
        XCTAssertTrue(RoomMentions.mentions(in: "@allison", room: roomJID, nicks: [], everyone: true).isEmpty, "a longer word is not @all")
    }

    func testTheEveryoneEntryFollowsTheQuery() {
        XCTAssertTrue(RoomMentions.everyoneMatches("", label: "Everyone in the group"))
        XCTAssertTrue(RoomMentions.everyoneMatches("al", label: "Everyone in the group"))
        XCTAssertTrue(RoomMentions.everyoneMatches("Ever", label: "Everyone in the group"))
        XCTAssertFalse(RoomMentions.everyoneMatches("ann", label: "Everyone in the group"))
    }
}
