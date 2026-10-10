import Foundation
import XCTest
@testable import AnotherIM

/// What RoomViewModel's actions send and how a refusal surfaces.
extension RoomViewModelTests {
    // MARK: Actions

    func testActionsAndTheirRefusals() async throws {
        let fixture = try await makeModel(refuse: ["muc.kick": "not-allowed"])
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.perform(.makeModerator, nick: "ann", jid: "")
        XCTAssertEqual(transport.last("muc", "role")?.args["role"], "moderator")
        XCTAssertNil(model.lastError)
        await model.perform(.kick, nick: "ann", jid: "", reason: "bye")
        XCTAssertEqual(model.lastError, "not-allowed")
        XCTAssertFalse(model.isWorking)
    }

    func testEncryptionSwitchShowsTheRefusalAndRereads() async throws {
        let fixture = try await makeModel(refuse: ["omemo.set_enabled": "not eligible: anonymous"])
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        let reads = transport.calls("omemo", "room_status").count
        await model.setEncryption(true)
        XCTAssertEqual(model.lastError, "not eligible: anonymous")
        XCTAssertEqual(transport.calls("omemo", "room_status").count, reads + 1, "the status is read again either way")
    }

    func testNotificationModeRevertsOnRefusal() async throws {
        let model = try await makeModel(refuse: ["bookmarks.set_notification": "item-not-found"]).model
        await model.start()
        await model.setNotificationMode(.none)
        XCTAssertEqual(model.notificationMode, .mentions, "back to what the server holds")
        XCTAssertNotNil(model.lastError)
    }

    func testFollowingOnAServerWithoutMucSub() async throws {
        let fixture = try await makeModel(mucsub: false)
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.setFollowed(true)
        XCTAssertNotNil(model.lastError)
        XCTAssertNil(transport.last("mucsub", "subscribe"))
        XCTAssertNil(model.state.subscription)
    }

    func testFollowingAndUnfollowing() async throws {
        let fixture = try await makeModel(mucsub: true)
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.setFollowed(true)
        XCTAssertEqual(model.state.subscription, "me")
        XCTAssertEqual(transport.last("mucsub", "subscribe")?.args["nick"], "me")
        await model.setFollowed(false)
        XCTAssertNil(model.state.subscription)
        XCTAssertNotNil(transport.last("mucsub", "unsubscribe"))
    }

    func testLeaveForgetsAndUnfollows() async throws {
        let fixture = try await makeModel(mucsub: true)
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.setFollowed(true)
        await model.leave()
        await settle()
        XCTAssertTrue(model.didForget)
        XCTAssertNotNil(transport.last("bookmarks", "leave"))
        XCTAssertEqual(transport.last("chatlist", "close")?.args["jid"], "team@conf.example.org?join")
        XCTAssertNotNil(transport.last("mucsub", "unsubscribe"))
    }

    func testARefusedDestroyForgetsNothing() async throws {
        let fixture = try await makeModel(refuse: ["muc.destroy_room": "forbidden"])
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.destroy(reason: "x")
        XCTAssertFalse(model.didForget)
        XCTAssertEqual(model.lastError, "forbidden")
        XCTAssertNil(transport.last("bookmarks", "remove"))
    }

    func testRejoinPicksTheRightCall() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.rejoin()
        await settle()
        XCTAssertNotNil(transport.last("bookmarks", "force_join"), "an autojoin bookmark is joined again as it is")
        XCTAssertEqual(transport.last("chatlist", "reopen")?.args["jid"], "team@conf.example.org?join")

        transport.clear()
        await model.rejoin(nick: "me_", password: "pw")
        await settle()
        XCTAssertNil(transport.last("bookmarks", "force_join"))
        XCTAssertEqual(transport.last("bookmarks", "item")?.args["nick"], "me_")
        XCTAssertEqual(transport.last("bookmarks", "item")?.args["password"], "pw")
        XCTAssertEqual(transport.last("bookmarks", "item")?.args["autojoin"], 1)
    }

    func testInviteGoesThroughMembershipInAMembersOnlyRoom() async throws {
        let fixture = try await makeModel(refuse: ["muc.affiliation": "forbidden"])
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        let failed = await model.invite(["bob@example.org"])
        XCTAssertEqual(failed, ["bob@example.org": "forbidden"])
        await settle()
        XCTAssertNil(transport.last("muc", "invite"))
    }

    func testNickChangeIgnoresBlanksAndTheSameNick() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.setNick("  ")
        await model.setNick("me")
        await settle()
        XCTAssertNil(transport.last("bookmarks", "nick"))
        await model.setNick(" new ")
        await settle()
        XCTAssertEqual(transport.last("bookmarks", "nick")?.args["nick"], "new")
    }

    func testVoiceRequestsAreAnsweredAndCleared() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("muc", "VoiceRequest", args(["nick": "v", "from": "v@x"]))
        await eventually { !model.state.voiceRequests.isEmpty }
        await model.answer(model.state.voiceRequests[0], allow: true)
        XCTAssertTrue(model.state.voiceRequests.isEmpty)
        await settle()
        XCTAssertEqual(transport.last("muc", "answer_voice_request")?.args, ["acc": "me@example.org", "jid": "team@conf.example.org", "nick": "v", "requester": "v@x", "allow": 1])
        await model.requestVoice()
        XCTAssertNotNil(model.toast)
    }

    func testADemotionTakesModerationOffTheCells() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        XCTAssertTrue(model.authors.canModerate, "a moderator in a room with XEP-0425")
        transport.emit("muc", "Presence", args(["nick": "me", "occupant": ["nick": "me", "role": "participant", "affiliation": "member"]]))
        await eventually { !model.authors.canModerate }
        XCTAssertFalse(model.state.abilities.canModerateMessages)
        transport.emit("muc", "NickChanged", args(["oldNick": "me", "newNick": "me2", "self": true]))
        await eventually { model.authors.myNick == "me2" }
    }
}
