import Foundation
import XCTest
@testable import AnotherIM

/// `RoomViewModel` over a runtime and the fake transport (GROUPCHATS-SPEC.md
/// §2, §3): what it reads on open, how events fold in, what each action
/// sends and how a refusal surfaces.
@MainActor
final class RoomViewModelTests: XCTestCase {
    let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    let room = try! BareJID("team@conf.example.org") // swiftlint:disable:this force_try

    /// The device's calls, as far as a group call asks.
    final class FakeAudio: GroupCallAudio {
        var hasLiveOneToOneCall = false
    }

    /// What makeModel hands a test.
    struct Fixture {
        let model: RoomViewModel
        let transport: FakeTransport
        let audio: FakeAudio
    }

    /// A server that answers the room reads; `refuse` names methods it fails, with the text.
    func makeModel(
        refuse: [String: String] = [:],
        affiliation: String = "owner",
        membersOnly: Bool = true,
        mucsub: Bool = false,
        omemoEnabled: Bool = false
    ) async throws -> Fixture {
        let (runtime, transport) = try await makeRuntime()
        let api = await runtime.api
        let audio = FakeAudio()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if let error = refuse["\(frame.module).\(frame.method)"] { return transport.fail(token, error) }
            switch (frame.module, frame.method) {
            case ("muc", "my_nick"): transport.answer(token, "me")
            case ("muc", "my_role"): transport.answer(token, "moderator")
            case ("muc", "my_affiliation"): transport.answer(token, .string(affiliation))
            case ("muc", "room_info"): transport.answer(token, ["jid": "team@conf.example.org", "fetched": true, "members_only": .bool(membersOnly), "name": "Team", "moderation": true])
            case ("muc", "get_subject"): transport.answer(token, "Hello")

            case ("muc", "occupants"): transport.answer(token, [
                ["nick": "me", "role": "moderator", "affiliation": "owner", "jid": "me@example.org/phone"],
                ["nick": "ann", "role": "participant", "affiliation": "member", "jid": "ann@example.org/pc", "caps": ["kick": true]]
            ])

            case ("muc", "members"): transport.answer(token, [["jid": "me@example.org", "affiliation": "owner"], ["jid": "ann@example.org", "affiliation": "member", "nick": "ann"]])

            case ("omemo", "room_status"): transport.answer(token, [
                "jid": "team@conf.example.org", "eligible": true, "enabled": .bool(omemoEnabled), "members": ["ann@example.org"],
                "member_list": "complete", "profile": "v2", "reasons": [], "unreachable": []
            ])

            case ("groupcall", "status"): transport.answer(token, ["active": false, "count": 0, "joined": false, "mode": "mesh"])
            case ("mucsub", "subscribed"): transport.answer(token, false)
            case ("mucsub", "supported"): transport.answer(token, .bool(mucsub))
            case ("author", "get"): transport.answer(token, ["team@conf.example.org/ann": "Ann A."])
            case ("color", "batch"): transport.answer(token, ["ann": "#112233", "me": "#445566"])
            case ("bookmarks", "get_notification"): transport.answer(token, "on-mention")
            default: transport.answer(token, "")
            }
        }
        let environment = RoomEnvironment(api: { api }, runtime: { runtime }, audio: { audio }, log: { _, _, _, _ in })
        let model = RoomViewModel(environment: environment, owner: owner, room: room, entry: ChatEntry(["jid": "team@conf.example.org?join", "kind": "muc", "name": "Team chat", "autojoin": true]))
        model.typingTick = .milliseconds(20)
        return Fixture(model: model, transport: transport, audio: audio)
    }

    func eventually(timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("the condition did not hold within \(timeout)", file: file, line: line)
    }

    func args(_ more: [String: JSONValue]) -> TackyArgs {
        var all: TackyArgs = ["acc": "me@example.org", "jid": "team@conf.example.org"]
        for (key, value) in more { all[key] = value }
        return all
    }

    // MARK: Opening

    func testStartReadsTheRoom() async throws {
        let fixture = try await makeModel(mucsub: true)
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        XCTAssertEqual(model.title, "Team chat", "the row's name first")
        XCTAssertEqual(model.state.me.nick, "me")
        XCTAssertTrue(model.state.me.isOwner)
        XCTAssertEqual(model.state.subject, "Hello")
        XCTAssertEqual(Set(model.state.occupants.keys), ["me", "ann"])
        XCTAssertEqual(model.state.members?.count, 2, "a members-only room's list is read at once")
        XCTAssertEqual(model.authors.names["team@conf.example.org/ann"], "Ann A.")
        XCTAssertEqual(model.authors.colors["ann"], "#112233")
        XCTAssertEqual(model.authors.realJIDs["ann"], "ann@example.org")
        XCTAssertEqual(model.authors.myNick, "me")
        XCTAssertEqual(model.notificationMode, .mentions)
        XCTAssertTrue(model.mucsubSupported)
        XCTAssertNil(transport.last("omemo", "prepare_chat"), "encryption off: nothing to prepare")
        model.stop()
    }

    func testAnOpenRoomsMembersAreReadOnlyWhenAsked() async throws {
        let fixture = try await makeModel(refuse: ["muc.my_affiliation": "x"], membersOnly: false)
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        XCTAssertNil(transport.last("muc", "members"))
        XCTAssertNil(model.state.members)
        await model.loadMembers()
        XCTAssertEqual(model.state.members?.count, 2)
    }

    func testEncryptedMembersArePrepared() async throws {
        let fixture = try await makeModel(omemoEnabled: true)
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        await settle()
        XCTAssertEqual(transport.calls("omemo", "prepare_chat").map { $0.args["jid"] }, ["ann@example.org"], "not ourselves")
        await model.loadMembers()
        await settle()
        XCTAssertEqual(transport.calls("omemo", "prepare_chat").count, 1, "once per member and session")
    }

    func testARoomThatRefusesEverythingStillOpens() async throws {
        let refusals = [
            "muc.my_nick", "muc.my_role", "muc.my_affiliation", "muc.room_info", "muc.get_subject", "muc.occupants",
            "omemo.room_status", "groupcall.status", "mucsub.subscribed", "muc.members", "author.get", "bookmarks.get_notification"
        ]
        let model = try await makeModel(refuse: Dictionary(uniqueKeysWithValues: refusals.map { ($0, "item-not-found") })).model
        await model.start()
        XCTAssertTrue(model.state.occupants.isEmpty)
        XCTAssertNil(model.notificationMode)
        XCTAssertNil(model.lastError, "reads failing quietly is not an error to show")
        XCTAssertEqual(model.title, "Team chat")
    }

    // MARK: Events

    func testEventsFoldInAndOtherRoomsAreIgnored() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("muc", "Presence", args(["nick": "bob", "occupant": ["nick": "bob", "role": "visitor", "affiliation": "none"]]))
        transport.emit("muc", "Presence", ["acc": "me@example.org", "jid": "other@conf.example.org", "nick": "x", "occupant": ["nick": "x"]])
        transport.emit("muc", "Presence", ["acc": "someone@else.org", "jid": "team@conf.example.org", "nick": "y", "occupant": ["nick": "y"]])
        await eventually { model.state.occupants["bob"] != nil }
        await settle()
        XCTAssertNil(model.state.occupants["x"], "another room")
        XCTAssertNil(model.state.occupants["y"], "another account")
    }

    func testKickedOurselvesShowsTheExit() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("muc", "Kicked", args(["nick": "me", "actor": "boss", "reason": "spam"]))
        await eventually { model.state.exit != nil }
        XCTAssertEqual(model.banner, .exit(.kicked(actor: "boss", reason: "spam")))
        XCTAssertFalse(model.canSend)
    }

    func testTheChatRowAndTypingAndAuthors() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "item": ["jid": "team@conf.example.org?join", "kind": "muc", "name": "Renamed", "room_state": "error", "room_reason": "forbidden"]])
        await eventually { model.title == "Renamed" }
        XCTAssertEqual(model.state.presence, .joined, "we are in: a stale error word on the row does not put us out")

        transport.emit("message", "ChatState", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "nick": "ann", "state": "composing"])
        await eventually { model.subtitle == "ann is typing…" }
        transport.emit("message", "ChatState", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "nick": "ann", "state": "paused"])
        await eventually { model.state.typing.isEmpty }

        transport.emit("author", "Changed", ["acc": "me@example.org", "chat": "team@conf.example.org?join", "from": "team@conf.example.org/ann", "name": "Anna"])
        await eventually { model.authors.names["team@conf.example.org/ann"] == "Anna" }

        transport.emit("chatlist", "Remove", ["acc": "me@example.org", "jid": "team@conf.example.org?join"])
        await eventually { model.entry == nil }
    }

    func testCaptchaForThisRoomOnly() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        let challenge: [String: JSONValue] = ["acc": "me@example.org", "id": "c1", "about": "join", "text": "", "known": true, "form": ["fields": []], "media": [:]]
        var other = challenge
        other["from"] = "other@conf.example.org"
        transport.emit("captcha", "Challenge", other)
        var ours = challenge
        ours["from"] = "team@conf.example.org"
        ours["id"] = "c2"
        transport.emit("captcha", "Challenge", ours)
        await eventually { model.captcha != nil }
        XCTAssertEqual(model.captcha?.id, "c2")

        await model.answerCaptcha(["ocr": "abc"])
        XCTAssertEqual(transport.last("captcha", "answer")?.args["values"], ["ocr": "abc"])
        XCTAssertNil(model.captcha)
    }

    func testAWrongCaptchaAnswerKeepsTheChallenge() async throws {
        let fixture = try await makeModel(refuse: ["captcha.answer": "not-acceptable"])
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("captcha", "Challenge", ["acc": "me@example.org", "id": "c", "from": "team@conf.example.org", "about": "", "text": "", "known": true, "form": ["fields": []], "media": [:]])
        await eventually { model.captcha != nil }
        await model.answerCaptcha([:])
        XCTAssertEqual(model.lastError, "not-acceptable")
        XCTAssertNotNil(model.captcha)
        await model.cancelCaptcha()
        XCTAssertNil(model.captcha)
        await settle()
        XCTAssertEqual(transport.last("captcha", "cancel")?.args["id"], "c")
    }

    func testNoticesBecomeToastsOnce() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        transport.emit("muc", "Decline", args(["from": "bob@example.org", "reason": "busy"]))
        await eventually { model.toast != nil }
        XCTAssertEqual(model.toast, "bob declined the invitation. busy")
        model.toast = nil
        transport.emit("muc", "Subject", args(["nick": "ann", "subject": "News"]))
        await eventually { model.toast != nil }
        XCTAssertEqual(model.toast, "ann changed the topic.")
    }

    func testABanReloadsTheMemberList() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        let before = transport.calls("muc", "members").count
        transport.emit("muc", "Banned", args(["nick": "ann"]))
        await eventually { transport.calls("muc", "members").count > before }
        await eventually { !model.state.stale.contains(.members) }
    }

    func testReconnectReloads() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        let transport = fixture.transport
        await model.start()
        XCTAssertFalse(model.isOnline)
        let before = transport.calls("muc", "room_info").count
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await eventually { model.isOnline }
        await eventually { transport.calls("muc", "room_info").count > before }
    }
}
