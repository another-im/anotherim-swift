import Foundation
import XCTest
@testable import AnotherIM

/// RoomViewModel's group calls, ordering and addressing, and its small rules.
extension RoomViewModelTests {
    // MARK: Group calls

    func testStartingACallAndAFailedStart() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        let started = await model.startCall(video: false)
        XCTAssertTrue(started)
        XCTAssertEqual(transport.last("groupcall", "start")?.args["chat"], "team@conf.example.org")

        let failing = try await makeModel(refuse: ["groupcall.start": "offline"]).model
        await failing.start()
        let failed = await failing.startCall(video: true)
        XCTAssertFalse(failed)
        XCTAssertEqual(failing.lastError, "offline")
    }

    func testALiveOneToOneCallHoldsTheLine() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        let audio = fixture.audio
        await model.start()
        audio.hasLiveOneToOneCall = true
        let started = await model.startCall(video: false)
        XCTAssertFalse(started)
        let joined = await model.joinCall(video: false)
        XCTAssertFalse(joined)
        XCTAssertNotNil(model.lastError)
        XCTAssertNil(transport.last("groupcall", "start"))
        XCTAssertNil(transport.last("groupcall", "join"))
    }

    func testAnEarlierErrorDoesNotSpoilALaterSuccess() async throws {
        let model = try await makeModel().model
        await model.start()
        model.lastError = "an old refusal still on screen"
        let started = await model.startCall(video: false)
        XCTAssertTrue(started)
        await model.destroy(reason: nil)
        XCTAssertTrue(model.didForget, "judged by the call's own answer")
        await model.setNotificationMode(.none)
        XCTAssertEqual(model.notificationMode, RoomPresentation.NotificationMode.none)
    }

    func testTheCallsEventsFoldIntoTheRoom() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("groupcall", "Started", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        transport.emit("groupcall", "Joined", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        await eventually { model.state.call.joined }
        XCTAssertEqual(model.state.call.room, "call@conf.example.org")
        transport.emit("groupcall", "Left", ["acc": "me@example.org", "jid": "call@conf.example.org", "reason": "disconnected"])
        await eventually { !model.state.call.joined }
    }

    func testJoiningAndLeavingTheCallUseItsOwnRoom() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("groupcall", "Changed", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org", "active": true, "count": 2, "joined": false])
        await eventually { model.state.call.active }
        await model.joinCall(video: false)
        XCTAssertEqual(transport.last("groupcall", "join")?.args["jid"], "call@conf.example.org")
        await model.leaveCall()
        XCTAssertEqual(transport.last("groupcall", "leave")?.args["jid"], "call@conf.example.org")
    }

    func testAHostedCallSurvivesAReload() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("groupcall", "Joined", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        await eventually { model.state.call.joined }
        await model.reload()
        XCTAssertEqual(model.state.call.room, "call@conf.example.org", "the room's own status does not know a hosted call")
        XCTAssertTrue(model.state.call.joined)
    }

    func testLeavingWithNoCallSendsNothing() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.leaveCall()
        XCTAssertNil(transport.last("groupcall", "leave"))
    }

    // MARK: Ordering and addressing

    func testEventsDuringTheLoadAreNotUndoneByIt() async throws {
        let (runtime, transport) = try await makeRuntime()
        let api = await runtime.api
        // The room takes us in while the screen is still reading it: the
        // answers say "not in", the events that land meanwhile say "in".
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "my_role" {
                transport.emit("muc", "Joined", ["acc": "me@example.org", "jid": "team@conf.example.org", "nick": "me"])
                transport.emit("muc", "Presence", ["acc": "me@example.org", "jid": "team@conf.example.org", "nick": "me", "occupant": ["nick": "me", "role": "participant", "affiliation": "member"]])
            }
            transport.answer(token, frame.method == "my_nick" ? "me" : "")
        }
        let environment = RoomEnvironment(api: { api }, runtime: { runtime }, audio: { nil }, log: { _, _, _, _ in })
        let model = RoomViewModel(environment: environment, owner: owner, room: room)
        await model.start()
        await eventually { model.state.me.role == "participant" }
        XCTAssertEqual(model.state.presence, .joined)
        XCTAssertNotNil(model.state.occupants["me"])
        XCTAssertTrue(model.state.me.isPresent)
    }

    func testAPrivateChatsRowIsNotTheRoomsRow() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "team@conf.example.org/ann", "item": ["jid": "team@conf.example.org/ann", "name": "ann (PM)"]])
        transport.emit("chatlist", "Remove", ["acc": "me@example.org", "jid": "team@conf.example.org/ann"])
        await settle()
        await settle()
        XCTAssertEqual(model.title, "Team chat")
        XCTAssertNotNil(model.entry)
    }

    func testAMemberInvitesWithoutNamingMembers() async throws {
        let fixture = try await makeModel(affiliation: "member")
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        let failed = await model.invite(["bob@example.org"])
        await settle()
        XCTAssertTrue(failed.isEmpty)
        XCTAssertNil(transport.last("muc", "affiliation"), "only an admin may set an affiliation; the room admits the invitee")
        XCTAssertEqual(transport.last("muc", "invite")?.args["to"], "bob@example.org")
    }

    // MARK: Small rules

    func testHexColours() {
        XCTAssertEqual(RoomAuthorsModel.rgb(hex: "#ff8000").map { [$0.red, $0.green, $0.blue] }, [1, 128.0 / 255, 0])
        XCTAssertNotNil(RoomAuthorsModel.rgb(hex: "00FF00"))
        XCTAssertNil(RoomAuthorsModel.rgb(hex: "#fff"))
        XCTAssertNil(RoomAuthorsModel.rgb(hex: "#gg0000"))
        XCTAssertNil(RoomAuthorsModel.rgb(hex: "+12345"))
    }

    func testLetterKeysAreStablePerNick() {
        let authors = RoomAuthorsModel(room: "team@conf.example.org", account: "me@example.org")
        XCTAssertEqual(authors.letterKey(forNick: "ann"), authors.letterKey(forNick: "ann"))
        XCTAssertNotEqual(authors.letterKey(forNick: "ann"), authors.letterKey(forNick: "bob"))
        XCTAssertEqual(authors.letterKey(forNick: "Анна с пробелом")?.domain, "conf.example.org", "any nick makes a valid key")
        XCTAssertNotNil(RoomAuthorsModel().letterKey(forNick: "x"), "even without a room")
    }

    func testStopIsCounted() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await model.start()
        model.stop()
        transport.emit("muc", "Presence", args(["nick": "zed", "occupant": ["nick": "zed"]]))
        await eventually { model.state.occupants["zed"] != nil }
        model.stop()
        transport.emit("muc", "Presence", args(["nick": "yan", "occupant": ["nick": "yan"]]))
        await settle()
        XCTAssertNil(model.state.occupants["yan"], "the last screen gone: no more listening")
    }
}
