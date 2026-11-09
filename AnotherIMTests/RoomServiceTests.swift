import Foundation
import XCTest
@testable import AnotherIM

/// The group chat calls over the fake transport (GROUPCHATS-SPEC.md §3, §6):
/// the frames `TackyAPI+Rooms` sends, `RoomService`'s loading and actions,
/// and `RoomCreator`'s whole creation flow with each way it can fail.
final class RoomServiceTests: XCTestCase {
    private let account = "me@example.org"
    private let roomJID = "room@conf.example.org"

    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    // MARK: - Frames

    func testMucFramesKeyTheRoomAsJidAndLeaveEmptyOptionsOut() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }

        try await api.mucSetAffiliation(account, jid: roomJID, target: "bob@x", affiliation: "member", nick: "", reason: "")
        XCTAssertEqual(transport.last("muc", "affiliation")?.args, ["acc": .string(account), "jid": .string(roomJID), "target": "bob@x", "affiliation": "member"])
        try await api.mucSetRole(account, jid: roomJID, nick: "b", role: "visitor", reason: "quiet")
        XCTAssertEqual(transport.last("muc", "role")?.args, ["acc": .string(account), "jid": .string(roomJID), "nick": "b", "role": "visitor", "reason": "quiet"])
        try await api.mucKick(account, jid: roomJID, nick: "b")
        XCTAssertEqual(transport.last("muc", "kick")?.args, ["acc": .string(account), "jid": .string(roomJID), "nick": "b"])
        try await api.mucDestroyRoom(account, jid: roomJID, reason: "", altRoom: "")
        XCTAssertEqual(transport.last("muc", "destroy_room")?.args, ["acc": .string(account), "jid": .string(roomJID)])
        try await api.mucSetAvatar(account, jid: roomJID, data: nil)
        XCTAssertEqual(transport.last("muc", "set_avatar")?.args, ["acc": .string(account), "jid": .string(roomJID)], "no data, no type: removal")
        try await api.mucSetAvatar(account, jid: roomJID, data: Data([1, 2]))
        XCTAssertEqual(transport.last("muc", "set_avatar")?.args["data"], "AQI=")
        XCTAssertEqual(transport.last("muc", "set_avatar")?.args["type"], "image/png")
        try await api.mucAcceptInvite(account, chat: "a@x", timestamp: 77)
        XCTAssertEqual(transport.last("muc", "accept_invite")?.args, ["acc": .string(account), "chat": "a@x", "timestamp": 77])
        try await api.mucDeclineInvite(account, chat: "a@x", timestamp: 77, reason: "")
        XCTAssertEqual(transport.last("muc", "decline_invite")?.args, ["acc": .string(account), "chat": "a@x", "timestamp": 77])
    }

    func testNotifiesAreNotifies() async throws {
        let (api, transport) = try await makeAPI()
        await api.mucInvite(account, jid: roomJID, to: "bob@x")
        await api.mucSetSubject(account, jid: roomJID, subject: "Topic")
        await api.mucRequestVoice(account, jid: roomJID)
        await api.mucAnswerVoiceRequest(account, jid: roomJID, nick: "v", requester: "", allow: true)
        await api.mucLeave(account, jid: roomJID)
        await api.captchaCancel(account, id: "c1")
        await settle()
        for (module, method) in [("muc", "invite"), ("muc", "subject"), ("muc", "request_voice"), ("muc", "answer_voice_request"), ("muc", "leave"), ("captcha", "cancel")] {
            let frame = transport.last(module, method)
            XCTAssertNotNil(frame, "\(module) \(method)")
            XCTAssertNil(frame?.token, "\(module) \(method) is a notify")
        }
        XCTAssertEqual(transport.last("muc", "subject")?.args["body"], "Topic")
        XCTAssertEqual(transport.last("muc", "answer_voice_request")?.args, ["acc": .string(account), "jid": .string(roomJID), "nick": "v", "allow": 1])
    }

    func testMessageSendCarriesMentionsOnlyWhenThereAreSome() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in 1 }
        try await api.messageSend(account, chat: "room@conf?join", body: "hi")
        XCTAssertTrue(transport.last("message", "send")?.args["mentions"].isNull ?? false)
        try await api.messageSend(account, chat: "room@conf?join", body: "@Ann hi", mentions: [TackyTypes.Mention(begin: 1, end: 4, uri: "xmpp:room@conf/Ann")])
        let mentions = transport.last("message", "send")?.args["mentions"]
        XCTAssertEqual(mentions?[0]["begin"], 1)
        XCTAssertEqual(mentions?[0]["end"], 4)
        XCTAssertEqual(mentions?[0]["uri"], "xmpp:room@conf/Ann")
    }

    func testRepliesAreRead() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { frame in
            switch frame.method {
            case "discover_rooms": return [["jid": "A@conf", "name": "A", "occupants": 3], ["jid": "b@conf"]]
            case "get_list": return [["jid": "Bad@x", "affiliation": "outcast", "reason": "spam"]]
            case "members": return [["jid": "a@x", "affiliation": "owner", "nick": "a"]]
            case "set_enabled": return false
            default: return ""
            }
        }
        let rooms = try await api.mucDiscoverRooms(account, service: "conf")
        XCTAssertEqual(rooms.map(\.jid), ["a@conf", "b@conf"])
        XCTAssertEqual(rooms.map(\.occupants), [3, nil])
        let banned = try await api.mucGetList(account, jid: roomJID, what: "outcast")
        XCTAssertEqual(banned, [RoomListItem(jid: "bad@x", affiliation: "outcast", reason: "spam")])
        XCTAssertEqual(transport.last("muc", "get_list")?.args["what"], "outcast")
        let members = try await api.mucMembers(account, jid: roomJID)
        XCTAssertEqual(members.first?.affiliation, "owner")
        let enabled = try await api.omemoSetEnabledChecked(account, jid: roomJID, enabled: true)
        XCTAssertFalse(enabled)
        XCTAssertNotNil(transport.last("omemo", "set_enabled")?.token, "the checked switch waits for the answer")
    }

    func testCheckedOMEMOSwitchThrowsTheReasons() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            if let token = frame.token { transport?.fail(token, "not eligible: not_members_only") }
        }
        do {
            try await api.omemoSetEnabledChecked(account, jid: roomJID, enabled: true)
            XCTFail("refused")
        } catch {
            XCTAssertEqual(XMPPError.from(error).message, "not eligible: not_members_only")
        }
    }

    // MARK: - Loading

    func testLoadReadsEverythingAndToleratesRefusals() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "my_nick"): transport.answer(token, "me")
            case ("muc", "my_role"): transport.answer(token, "moderator")
            case ("muc", "my_affiliation"): transport.answer(token, "owner")
            case ("muc", "my_occupant_id"): transport.fail(token, "no occupant id")
            case ("muc", "room_info"): transport.answer(token, ["jid": "room@conf.example.org", "fetched": true, "members_only": true, "name": "Team"])
            case ("muc", "get_subject"): transport.answer(token, "Hello")
            case ("muc", "occupants"): transport.answer(token, [["nick": "me", "role": "moderator", "affiliation": "owner"], ["nick": "ann"], ["nick": ""]])
            case ("omemo", "room_status"): transport.fail(token, "not a room")
            case ("groupcall", "status"): transport.answer(token, ["active": true, "count": 2, "joined": false, "mode": "mesh"])
            case ("mucsub", "subscribed"): transport.fail(token, "not implemented")
            default: transport.answer(token, "")
            }
        }
        let state = await RoomService(api: api, account: "ME@example.org", room: "Room@conf.example.org?join").load()
        XCTAssertEqual(state.room, roomJID)
        XCTAssertEqual(state.me, RoomSelf(nick: "me", role: "moderator", affiliation: "owner", occupantID: ""))
        XCTAssertEqual(state.presence, .joined)
        XCTAssertEqual(state.info?.name, "Team")
        XCTAssertEqual(state.subject, "Hello")
        XCTAssertTrue(state.subjectKnown)
        XCTAssertEqual(Set(state.occupants.keys), ["me", "ann"], "a nickless occupant is dropped")
        XCTAssertNil(state.omemo)
        XCTAssertEqual(state.call, RoomCallState(room: roomJID, active: true, count: 2, joined: false))
        XCTAssertNil(state.subscription)
    }

    func testLoadOfARoomThatAnswersNothing() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            if let token = frame.token { transport?.fail(token, "item-not-found") }
        }
        let state = await RoomService(api: api, account: account, room: roomJID).load()
        XCTAssertEqual(state, RoomState(room: roomJID, account: account), "nothing invented")
    }

    func testAnUnfetchedRoomInfoIsNotTaken() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { frame in
            switch frame.method {
            case "room_info": return ["jid": "room@conf.example.org", "fetched": false]
            case "subscribed": return true
            case "my_nick": return "me"
            default: return ""
            }
        }
        let state = await RoomService(api: api, account: account, room: roomJID).load()
        XCTAssertNil(state.info)
        XCTAssertEqual(state.subscription, "me")
        XCTAssertEqual(state.presence, .unknown, "no role: not in the room")
    }

    // MARK: - Actions

    func testPerformSendsTheRightCall() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        let service = RoomService(api: api, account: account, room: roomJID)

        try await service.perform(.kick, nick: "b", jid: "", reason: "bye")
        XCTAssertEqual(transport.last("muc", "kick")?.args["reason"], "bye")
        try await service.perform(.grantVoice, nick: "b", jid: "")
        XCTAssertEqual(transport.last("muc", "role")?.args["role"], "participant")
        try await service.perform(.ban, nick: "b", jid: "Bob@X/phone", reason: "spam")
        XCTAssertEqual(transport.last("muc", "affiliation")?.args, [
            "acc": .string(account), "jid": .string(roomJID), "target": "bob@x", "affiliation": "outcast", "nick": "b", "reason": "spam"
        ])
        try await service.perform(.makeAdmin, nick: "", jid: "c@x")
        XCTAssertEqual(transport.last("muc", "affiliation")?.args, ["acc": .string(account), "jid": .string(roomJID), "target": "c@x", "affiliation": "admin"])
        try await service.unban("Bad@X")
        XCTAssertEqual(transport.last("muc", "affiliation")?.args["affiliation"], "none")
        XCTAssertEqual(transport.last("muc", "affiliation")?.args["target"], "bad@x")
    }

    func testPerformRefusesWhatCannotBeAddressed() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        let service = RoomService(api: api, account: account, room: roomJID)
        do {
            try await service.perform(.ban, nick: "hidden", jid: "")
            XCTFail("no JID")
        } catch {
            XCTAssertEqual(error as? RoomServiceError, .unknownJID)
        }
        do {
            try await service.perform(.revokeVoice, nick: "", jid: "a@x")
            XCTFail("not present")
        } catch {
            XCTAssertEqual(error as? RoomServiceError, .notPresent)
        }
        XCTAssertTrue(transport.sent.isEmpty, "nothing went out")
        XCTAssertNotNil(RoomServiceError.unknownJID.errorDescription)
    }

    func testPerformPassesTheRoomsRefusalOn() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            if let token = frame.token { transport?.fail(token, "not-allowed") }
        }
        do {
            try await RoomService(api: api, account: account, room: roomJID).perform(.kick, nick: "b", jid: "")
            XCTFail("refused")
        } catch {
            XCTAssertEqual(XMPPError.from(error).message, "not-allowed")
        }
    }

    func testInviteMakesMembersFirstAndSkipsTheRefused() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.args["target"] == "no@x" {
                transport.fail(token, "forbidden")
            } else {
                transport.answer(token, "")
            }
        }
        let service = RoomService(api: api, account: account, room: roomJID)
        let failed = await service.invite(["Yes@x", "no@x", "yes@x", "me@example.org", "bad jid", roomJID], membersOnly: true, reason: "join")
        await settle()
        XCTAssertEqual(failed, ["no@x": "forbidden"])
        XCTAssertEqual(transport.calls("muc", "affiliation").map { $0.args["target"] }, ["yes@x", "no@x"], "deduped, ourselves and the room left out")
        XCTAssertEqual(transport.calls("muc", "invite").map { $0.args["to"] }, ["yes@x"], "the refused one is not invited")
        XCTAssertEqual(transport.last("muc", "invite")?.args["reason"], "join")
    }

    func testInviteToAnOpenRoomOnlyInvites() async throws {
        let (api, transport) = try await makeAPI()
        let failed = await RoomService(api: api, account: account, room: roomJID).invite(["a@x"], membersOnly: false)
        await settle()
        XCTAssertTrue(failed.isEmpty)
        XCTAssertTrue(transport.calls("muc", "affiliation").isEmpty)
        XCTAssertEqual(transport.calls("muc", "invite").count, 1)
    }

    func testLeaveRemoveDestroy() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        let service = RoomService(api: api, account: account, room: roomJID)

        await service.leave(unsubscribe: true)
        await settle()
        XCTAssertEqual(transport.sentMethods, ["bookmarks leave", "chatlist close", "mucsub unsubscribe"])
        XCTAssertEqual(transport.last("chatlist", "close")?.args["jid"], "room@conf.example.org?join", "the chat, not the room")

        transport.clear()
        await service.leave(unsubscribe: false)
        await settle()
        XCTAssertEqual(transport.sentMethods, ["bookmarks leave", "chatlist close"])

        transport.clear()
        await service.remove(unsubscribe: true, clearHistory: true)
        await settle()
        XCTAssertEqual(transport.sentMethods, ["bookmarks remove", "mucsub unsubscribe", "message clear_history"])
        XCTAssertEqual(transport.last("message", "clear_history")?.args["chat"], "room@conf.example.org?join")

        transport.clear()
        try await service.destroy(reason: "done")
        await settle()
        XCTAssertEqual(transport.sentMethods, ["muc destroy_room", "bookmarks remove"])
    }

    func testDestroyRefusedForgetsNothing() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            if let token = frame.token { transport?.fail(token, "forbidden") }
        }
        do {
            try await RoomService(api: api, account: account, room: roomJID).destroy(reason: nil)
            XCTFail("refused")
        } catch {}
        await settle()
        XCTAssertEqual(transport.sentMethods, ["muc destroy_room"], "the bookmark stays when the room does")
    }

    func testFollowAfterJoinFindsANick() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch frame.method {
            case "supported": transport.answer(token, true)
            case "my_nick": transport.fail(token, "not joined")
            case "default_nick": transport.answer(token, "")
            default: transport.answer(token, "")
            }
        }
        let service = RoomService(api: api, account: account, room: roomJID)
        let given = await service.followAfterJoin(preferredNick: "  anna ")
        XCTAssertTrue(given)
        XCTAssertEqual(transport.last("mucsub", "subscribe")?.args["nick"], "anna")
        XCTAssertNil(transport.last("muc", "my_nick"), "a given nick needs no lookup")

        transport.clear()
        _ = await service.followAfterJoin(preferredNick: nil)
        XCTAssertEqual(transport.sentMethods, ["muc my_nick", "bookmarks default_nick", "mucsub supported", "mucsub subscribe"])
        XCTAssertEqual(transport.last("mucsub", "subscribe")?.args["nick"], "me", "the localpart, last")
    }

    func testSubscribeOnlyWhereSupported() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { frame in frame.method == "supported" ? false : "" }
        let service = RoomService(api: api, account: account, room: roomJID)
        let unsupported = await service.subscribeIfSupported(nick: "me")
        XCTAssertFalse(unsupported)
        XCTAssertNil(transport.last("mucsub", "subscribe"))
        let noNick = await service.subscribeIfSupported(nick: "")
        XCTAssertFalse(noNick)

        transport.answerRequests { frame in frame.method == "supported" ? true : "" }
        let supported = await service.subscribeIfSupported(nick: "me")
        XCTAssertTrue(supported)
        XCTAssertEqual(transport.last("mucsub", "subscribe")?.args, ["acc": .string(account), "jid": .string(roomJID), "nick": "me"])

        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "supported" {
                transport.answer(token, true)
            } else {
                transport.fail(token, "forbidden")
            }
        }
        let refused = await service.subscribeIfSupported(nick: "me")
        XCTAssertFalse(refused)
    }
}
