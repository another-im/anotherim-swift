import Foundation
import XCTest
@testable import AnotherIM

/// The backend's room frames folded into `XMPPEvent` (GROUPCHATS-SPEC.md §2):
/// every `muc`, `bookmarks`, `mucsub`, `groupcall` event and the room-scoped
/// `omemo` ones, plus the message fields rooms need.
final class RoomEventTests: XCTestCase {
    private func kind(_ module: String, _ name: String, _ args: [String: JSONValue]) -> XMPPEventKind {
        var all = args
        all["acc"] = "me@example.org"
        return XMPPEvent(TackyEvent(module: module, name: name, args: .object(all))).kind
    }

    private func room(_ module: String, _ name: String, _ args: [String: JSONValue]) -> RoomEvent? {
        if case .room(let event) = kind(module, name, args) { return event }
        return nil
    }

    func testMucEventsAreTypedAndTheRoomNormalised() {
        XCTAssertEqual(room("muc", "<Joining>", ["jid": "Room@Conf.example"]), .joining(room: "room@conf.example"))
        XCTAssertEqual(room("muc", "Joined", ["jid": "room@conf.example", "nick": "me"]), .joined(room: "room@conf.example", nick: "me"))
        XCTAssertEqual(
            room("muc", "Left", ["jid": "room@conf.example", "nick": "me", "involuntary": true, "codes": [307, 110]]),
            .left(room: "room@conf.example", nick: "me", involuntary: true, codes: [307, 110])
        )
        XCTAssertEqual(room("muc", "Left", ["jid": "room@conf.example"]), .left(room: "room@conf.example", nick: "", involuntary: false, codes: []))
        XCTAssertEqual(room("muc", "Error", ["jid": "room@conf.example", "error": "forbidden"]), .error(room: "room@conf.example", text: "forbidden"))
        XCTAssertEqual(
            room("muc", "NickChanged", ["jid": "room@conf.example", "oldNick": "a", "newNick": "b", "self": true]),
            .nickChanged(room: "room@conf.example", old: "a", new: "b", isSelf: true)
        )
        XCTAssertEqual(
            room("muc", "Kicked", ["jid": "room@conf.example", "nick": "x", "actor": "mod", "reason": "spam"]),
            .kicked(room: "room@conf.example", nick: "x", actor: "mod", reason: "spam")
        )
        XCTAssertEqual(room("muc", "Banned", ["jid": "room@conf.example", "nick": "x"]), .banned(room: "room@conf.example", nick: "x", actor: "", reason: ""))
        XCTAssertEqual(
            room("muc", "AffiliationChanged", ["jid": "room@conf.example", "target": "Bob@Example.org", "affiliation": "member"]),
            .affiliationChanged(room: "room@conf.example", target: "bob@example.org", affiliation: "member")
        )
        XCTAssertEqual(room("muc", "Subject", ["jid": "room@conf.example", "nick": "a", "subject": "Hi"]), .subject(room: "room@conf.example", nick: "a", subject: "Hi"))
        XCTAssertEqual(room("muc", "ConfigChanged", ["jid": "room@conf.example", "codes": [172]]), .configChanged(room: "room@conf.example", codes: [172]))
        XCTAssertEqual(room("muc", "RoomCreated", ["jid": "room@conf.example"]), .created(room: "room@conf.example"))
        XCTAssertEqual(
            room("muc", "Destroyed", ["jid": "room@conf.example", "altRoom": "New@Conf.example", "reason": "moved"]),
            .destroyed(room: "room@conf.example", altRoom: "new@conf.example", reason: "moved")
        )
        XCTAssertEqual(room("muc", "Invite", ["jid": "room@conf.example", "from": "a@b", "reason": "come"]), .invite(room: "room@conf.example", from: "a@b", reason: "come"))
        XCTAssertEqual(room("muc", "Decline", ["jid": "room@conf.example", "from": "a@b"]), .decline(room: "room@conf.example", from: "a@b", reason: ""))
        XCTAssertEqual(
            room("muc", "VoiceRequest", ["jid": "room@conf.example", "nick": "v", "from": "v@x"]),
            .voiceRequest(room: "room@conf.example", nick: "v", from: "v@x")
        )
    }

    func testPresenceCarriesTheOccupantWithItsCaps() throws {
        let event = room("muc", "Presence", [
            "jid": "room@conf.example", "nick": "ann",
            "occupant": ["nick": "ann", "role": "participant", "affiliation": "member", "jid": "ann@example.org/phone",
                "caps": ["kick": true, "ban": false], "occupant_id": "id1"]
        ])
        guard case .presence(let roomJID, let occupant)? = event else { return XCTFail("expected a presence event, got \(String(describing: event))") }
        XCTAssertEqual(roomJID, "room@conf.example")
        XCTAssertEqual(occupant.nick, "ann")
        XCTAssertEqual(occupant.role, "participant")
        XCTAssertEqual(occupant.jid, "ann@example.org/phone")
        XCTAssertEqual(occupant.occupantId, "id1")
        XCTAssertTrue(occupant.caps.kick)
        XCTAssertFalse(occupant.caps.ban)
    }

    func testPresenceWithoutAnOccupantIsNotAnEvent() {
        XCTAssertNil(room("muc", "Presence", ["jid": "room@conf.example", "nick": "ann"]))
        XCTAssertEqual(kind("muc", "Presence", ["jid": "room@conf.example"]), .other)
    }

    func testPresenceTakesTheNickFromTheEventWhenTheOccupantLacksIt() {
        let event = room("muc", "Presence", ["jid": "room@conf.example", "nick": "ann", "occupant": ["role": "visitor"]])
        guard case .presence(_, let occupant)? = event else { return XCTFail("expected a presence event, got \(String(describing: event))") }
        XCTAssertEqual(occupant.nick, "ann")
    }

    func testUnavailableFallsBackToTheOccupantsNick() {
        XCTAssertEqual(
            room("muc", "Unavailable", ["jid": "room@conf.example", "occupant": ["nick": "z"], "codes": [303], "reason": "bye"]),
            .unavailable(room: "room@conf.example", nick: "z", codes: [303], reason: "bye")
        )
    }

    func testRoomInfoWithoutInfoIsDroppedAndAJIDlessOneUsesTheInfosJID() {
        XCTAssertNil(room("muc", "RoomInfo", ["jid": "room@conf.example"]))
        XCTAssertEqual(
            room("muc", "RoomInfo", ["info": ["jid": "Room@Conf.example", "fetched": true, "members_only": true]])?.room,
            "room@conf.example"
        )
    }

    func testBookmarksAndMucsub() {
        XCTAssertEqual(room("bookmarks", "Changed", ["jid": "room@conf.example", "action": "remove"]), .bookmarkChanged(room: "room@conf.example", action: "remove"))
        XCTAssertEqual(kind("bookmarks", "Changed", ["action": "clear"]), .other, "no room named")
        XCTAssertEqual(
            room("bookmarks", "RoomState", ["jid": "room@conf.example?join", "state": "error", "reason": "x"]),
            .bookmarkState(room: "room@conf.example", state: "error", reason: "x")
        )
        XCTAssertEqual(
            room("mucsub", "Subscribed", ["jid": "room@conf.example", "nick": "me", "events": ["messages"]]),
            .subscribed(room: "room@conf.example", nick: "me", events: ["messages"])
        )
        XCTAssertEqual(room("mucsub", "Unsubscribed", ["jid": "room@conf.example", "reason": "kicked"]), .unsubscribed(room: "room@conf.example", reason: "kicked"))
        XCTAssertEqual(room("mucsub", "Changed", ["jid": "room@conf.example"]), .subscriptionChanged(room: "room@conf.example"))
        XCTAssertEqual(
            room("mucsub", "SubscriberChanged", ["jid": "room@conf.example", "user_jid": "U@x", "nick": "u", "subscribed": false]),
            .subscriberChanged(room: "room@conf.example", user: "u@x", nick: "u", subscribed: false)
        )
    }

    func testRoomOMEMOEvents() throws {
        let status = room("omemo", "RoomStatus", ["jid": "room@conf.example", "status": [
            "jid": "room@conf.example", "eligible": true, "enabled": true, "members": ["a@x"], "member_list": "complete",
            "profile": "v2", "reasons": [], "unreachable": []
        ]])
        guard case .omemoStatus(_, let parsed)? = status else { return XCTFail("expected an omemoStatus event, got \(String(describing: status))") }
        XCTAssertTrue(parsed.eligible && parsed.enabled)
        XCTAssertEqual(parsed.memberList, "complete")
        guard case .omemoUnreachable(let roomJID, let members)? = room("omemo", "MembersUnreachable", ["jid": "room@conf.example", "members": [["jid": "b@x", "reason": "no_devices"]]]) else {
            return XCTFail("expected an omemoUnreachable event")
        }
        XCTAssertEqual(roomJID, "room@conf.example")
        XCTAssertEqual(members.map(\.jid), ["b@x"])
        XCTAssertEqual(members.map(\.reason), ["no_devices"])
        XCTAssertNil(room("omemo", "RoomStatus", ["jid": "room@conf.example"]), "no status")
        if case .omemoEnabled = kind("omemo", "Enabled", ["jid": "room@conf.example", "value": true]) {} else { XCTFail("1:1 events stay as they were") }
    }

    func testUnknownRoomEventsAreOther() {
        XCTAssertEqual(kind("muc", "Whatever", ["jid": "room@conf.example"]), .other)
        XCTAssertEqual(kind("mucsub", "Nope", [:]), .other)
        XCTAssertEqual(kind("groupcall", "Nope", [:]), .other)
    }

    func testGroupCallEvents() {
        func call(_ name: String, _ args: [String: JSONValue]) -> GroupCallEvent? {
            if case .groupCall(let event) = kind("groupcall", name, args) { return event }
            return nil
        }
        XCTAssertEqual(
            call("Changed", ["jid": "Call@Conf.x", "chat": "room@conf.x?join", "active": true, "count": 3, "joined": false]),
            .changed(room: "call@conf.x", chat: "room@conf.x", active: true, count: 3, joined: false)
        )
        XCTAssertEqual(
            call("Invited", ["jid": "call@conf.x", "chat": "room@conf.x?join", "from": "a@x", "timestamp": 1_700_000_000_000_000, "video": true]),
            .invited(room: "call@conf.x", chat: "room@conf.x", from: "a@x", timestamp: 1_700_000_000_000_000, video: true)
        )
        XCTAssertEqual(call("Started", ["jid": "call@conf.x", "chat": "room@conf.x"]), .started(room: "call@conf.x", chat: "room@conf.x"))
        XCTAssertEqual(call("StartFailed", ["chat": "room@conf.x", "reason": "offline"]), .startFailed(chat: "room@conf.x", reason: "offline"))
        XCTAssertEqual(call("Joined", ["jid": "call@conf.x"]), .joined(room: "call@conf.x", chat: ""))
        XCTAssertEqual(call("Left", ["jid": "call@conf.x", "reason": "left"]), .left(room: "call@conf.x", chat: "", reason: "left"))
        XCTAssertEqual(
            call("PeerJoined", ["jid": "call@conf.x", "nick": "n", "peer": "p@x/r", "sid": "s1", "video": false]),
            .peerJoined(room: "call@conf.x", nick: "n", peer: "p@x/r", sid: "s1", video: false)
        )
        XCTAssertEqual(
            call("PeerLeft", ["jid": "call@conf.x", "nick": "n", "peer": "", "sid": "s1", "reason": "left the call"]),
            .peerLeft(room: "call@conf.x", nick: "n", peer: "", sid: "s1", reason: "left the call")
        )
        XCTAssertEqual(call("Warning", ["jid": "call@conf.x", "reason": "hidden"]), .warning(room: "call@conf.x", reason: "hidden"))
        XCTAssertEqual(call("VideoPreview", ["jid": "call@conf.x", "id": "v"]), .videoPreview(room: "call@conf.x", chat: "", id: "v", name: ""))
    }

    func testGroupCallConcernsTheCallsRoomOrItsChat() {
        let changed = GroupCallEvent.changed(room: "call@conf.x", chat: "room@conf.x", active: true, count: 1, joined: false)
        XCTAssertTrue(changed.concerns(chat: "room@conf.x?join"))
        XCTAssertTrue(changed.concerns(chat: "Call@conf.x"))
        XCTAssertFalse(changed.concerns(chat: "other@conf.x"))
        XCTAssertTrue(GroupCallEvent.startFailed(chat: "room@conf.x", reason: "").concerns(chat: "room@conf.x"))
        XCTAssertFalse(GroupCallEvent.peerLeft(room: "call@conf.x", nick: "", peer: "", sid: "", reason: "").concerns(chat: "room@conf.x"), "a leg only names the call's room")
    }

    func testMessageFieldsRoomsNeed() {
        XCTAssertEqual(
            kind("message", "Retracted", ["jid": "room@conf.x?join", "timestamp": 5, "moderated_by": "room@conf.x/mod", "reason": "spam"]),
            .messageRetracted(jid: "room@conf.x?join", timestamp: 5, moderatedBy: "room@conf.x/mod", reason: "spam")
        )
        XCTAssertEqual(kind("message", "Retracted", ["jid": "a@b", "timestamp": 5]), .messageRetracted(jid: "a@b", timestamp: 5, moderatedBy: "", reason: ""))
        XCTAssertEqual(
            kind("message", "ChatState", ["jid": "room@conf.x?join", "state": "composing", "nick": "ann"]),
            .messageChatState(jid: "room@conf.x?join", state: "composing", nick: "ann")
        )
        XCTAssertEqual(kind("author", "Changed", ["chat": "room@conf.x?join", "from": "room@conf.x/a", "name": "Ann"]), .authorChanged(chat: "room@conf.x?join", names: ["room@conf.x/a": "Ann"]))
        XCTAssertEqual(
            kind("author", "Changed", ["chat": "room@conf.x?join", "authors": ["room@conf.x/a": "Ann", "room@conf.x/b": "Bob"]]),
            .authorChanged(chat: "room@conf.x?join", names: ["room@conf.x/a": "Ann", "room@conf.x/b": "Bob"])
        )
    }

    func testMessageStatusCarriesWhyItFailed() {
        XCTAssertEqual(
            kind("message", "Status", ["jid": "a@b", "timestamp": 5, "server_status": "failed", "error": "file too large"]),
            .messageStatus(jid: "a@b", timestamp: 5, serverStatus: "failed", remoteStatus: nil, failReason: nil, encryption: nil, error: "file too large")
        )
    }

    func testCaptchaChallenge() throws {
        let event = kind("captcha", "Challenge", ["id": "c1", "from": "room@conf.x", "about": "join", "text": "Solve", "known": true,
            "form": ["fields": [["var": "ocr", "type": "text-single", "label": "Text", "value": []]]], "media": [:]])
        guard case .captchaChallenge(let challenge) = event else { return XCTFail("\(event)") }
        XCTAssertEqual(challenge.id, "c1")
        XCTAssertEqual(challenge.form.fields.first?.var, "ocr")
    }

    // MARK: Wire rows

    func testChatEntryReadsTheRoomFields() {
        let entry = ChatEntry(["jid": "room@conf.x?join", "kind": "muc", "invited": true, "closed": true, "notify": "mentions", "room_state": "joining"])
        XCTAssertTrue(entry.isRoom)
        XCTAssertTrue(entry.invited)
        XCTAssertTrue(entry.closed)
        XCTAssertEqual(entry.notify, "mentions")
        XCTAssertTrue(ChatEntry(["jid": "room@conf.x?join", "groupchat": true]).isRoom, "a backend before `kind`")
        XCTAssertFalse(ChatEntry(["jid": "a@b"]).isRoom)
    }

    func testMessageReadsMentionsOccupantIDAndInvites() throws {
        let message = TackyMessage([
            "timestamp": 10, "occupant_id": "occ", "mentions": [["begin": 0, "end": 3, "uri": "xmpp:r@c/ann"]],
            "content": ["type": "invite", "body": "Join us", "room": "r@c", "inviter": "a@b", "reason": "pls", "state": "declined"]
        ])
        XCTAssertEqual(message.occupantID, "occ")
        XCTAssertEqual(message.mentions.first?.uri, "xmpp:r@c/ann")
        let invite = try XCTUnwrap(message.invite)
        XCTAssertEqual(invite, TackyRoomInvite(TackyMessageContent(["room": "r@c", "inviter": "a@b", "reason": "pls", "state": "declined"])))
        XCTAssertEqual(invite.state, .declined)
        XCTAssertEqual(message.body, "Join us", "the invitation text is the preview")
        XCTAssertNil(message.callInvite)
        XCTAssertEqual(TackyRoomInvite(TackyMessageContent(["state": "weird"])).state, .pending)
    }

    func testCallInvites() throws {
        let row = TackyMessage(["timestamp": 1, "content": ["type": "call_invite", "room": "c@conf", "video": true, "state": "pending", "active": false, "live": true]])
        let invite = try XCTUnwrap(row.callInvite)
        XCTAssertTrue(invite.video)
        XCTAssertEqual(invite.live, true)
        XCTAssertTrue(invite.isJoinable)
        XCTAssertFalse(TackyCallInvite(TackyMessageContent(["state": "declined"])).isJoinable)
        XCTAssertFalse(TackyCallInvite(TackyMessageContent(["state": "pending", "live": false])).isJoinable, "the call ended")
        XCTAssertTrue(TackyCallInvite(TackyMessageContent(["state": "pending"])).isJoinable, "unknown liveness: offer it")
        XCTAssertFalse(TackyCallInvite(TackyMessageContent(["state": "joined", "active": true])).isJoinable, "already in")
        XCTAssertEqual(TackyCallInvite(TackyMessageContent(["state": "ended"])).state, .other)
        XCTAssertNil(TackyMessage(["timestamp": 1, "retracted": true, "content": ["type": "call_invite"]]).callInvite)
    }

    func testContentKindsAndTheReasonField() {
        // A place is a card since the content cards; a poll is still a kind this app does not draw.
        XCTAssertEqual(TackyMessageContent(["type": "location", "body": "Here"]).type, .location)
        XCTAssertEqual(TackyMessageContent(["type": "poll", "body": "Here"]).type, .other)
        XCTAssertEqual(TackyMessage(["timestamp": 1, "content": ["type": "poll", "body": "Here"]]).body, "Here", "unknown kinds keep their text")
        XCTAssertEqual(TackyMessageContent([:]).type, .text)
        XCTAssertEqual(TackyMessageContent(["type": "call", "reason": "busy"]).reason, "busy")
        XCTAssertEqual(TackyMessage(["timestamp": 1, "content": ["type": "call", "state": "missed"]]).body, "")
    }
}
