import Foundation
import XCTest
@testable import AnotherIM

/// `RoomViewModel` over a runtime and the fake transport (GROUPCHATS-SPEC.md
/// §2, §3): what it reads on open, how events fold in, what each action
/// sends and how a refusal surfaces.
@MainActor
final class RoomViewModelTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let room = try! BareJID("team@conf.example.org") // swiftlint:disable:this force_try

    /// The device's calls, as far as a group call asks.
    final class FakeAudio: GroupCallAudio {
        var hasLiveOneToOneCall = false
    }

    // The tuple is destructured at each of the tests' call sites, `let (model, _, _) = ...`, which a named struct would only lengthen.
    /// A server that answers the room reads; `refuse` names methods it fails, with the text.
    func makeModel(
        refuse: [String: String] = [:],
        affiliation: String = "owner",
        membersOnly: Bool = true,
        mucsub: Bool = false,
        omemoEnabled: Bool = false,
        destroyed: DestroyedRooms? = nil
    ) async throws -> (RoomViewModel, FakeTransport, FakeAudio) { // swiftlint:disable:this large_tuple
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
        let environment = RoomEnvironment(api: { api }, runtime: { runtime }, audio: { audio }, log: { _, _, _, _ in }, destroyedRooms: { destroyed })
        let model = RoomViewModel(environment: environment, owner: owner, room: room, entry: ChatEntry(["jid": "team@conf.example.org?join", "kind": "muc", "name": "Team chat", "autojoin": true]))
        model.typingTick = .milliseconds(20)
        return (model, transport, audio)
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
        let (model, transport, _) = try await makeModel(mucsub: true)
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
        XCTAssertEqual(model.notificationMode, .all, "the row's level: not muted")
        XCTAssertTrue(model.mucsubSupported)
        XCTAssertNil(transport.last("omemo", "prepare_chat"), "encryption off: nothing to prepare")
        model.stop()
    }

    func testAnOpenRoomsMembersAreReadOnlyWhenAsked() async throws {
        let (model, transport, _) = try await makeModel(refuse: ["muc.my_affiliation": "x"], membersOnly: false)
        await model.start()
        XCTAssertNil(transport.last("muc", "members"))
        XCTAssertNil(model.state.members)
        await model.loadMembers()
        XCTAssertEqual(model.state.members?.count, 2)
    }

    func testEncryptedMembersArePrepared() async throws {
        let (model, transport, _) = try await makeModel(omemoEnabled: true)
        await model.start()
        await settle()
        XCTAssertEqual(transport.calls("omemo", "prepare_chat").map { $0.args["jid"] }, ["ann@example.org"], "not ourselves")
        await model.loadMembers()
        await settle()
        XCTAssertEqual(transport.calls("omemo", "prepare_chat").count, 1, "once per member and session")
    }

    func testARoomThatRefusesEverythingStillOpens() async throws {
        let refusals = ["muc.my_nick", "muc.my_role", "muc.my_affiliation", "muc.room_info", "muc.get_subject", "muc.occupants",
            "omemo.room_status", "groupcall.status", "mucsub.subscribed", "muc.members", "author.get"]
        let (model, _, _) = try await makeModel(refuse: Dictionary(uniqueKeysWithValues: refusals.map { ($0, "item-not-found") }))
        await model.start()
        XCTAssertTrue(model.state.occupants.isEmpty)
        XCTAssertEqual(model.notificationMode, .all, "the row's, asked of no one")
        XCTAssertNil(model.lastError, "reads failing quietly is not an error to show")
        XCTAssertEqual(model.title, "Team chat")
    }

    // MARK: Events

    func testEventsFoldInAndOtherRoomsAreIgnored() async throws {
        let (model, transport, _) = try await makeModel()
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
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await eventually { model.isOnline }
        transport.emit("muc", "Kicked", args(["nick": "me", "actor": "boss", "reason": "spam"]))
        await eventually { model.state.exit != nil }
        XCTAssertEqual(model.banner, .exit(.kicked(actor: "boss", reason: "spam")))
        XCTAssertEqual(model.gate?.kind, .notJoined)
        XCTAssertFalse(model.canSend)
        // The way back in: the composer is up again, and what it sends goes.
        transport.emit("muc", "Joining", args([:]))
        await eventually { model.state.presence == .joining }
        XCTAssertNil(model.gate)
        XCTAssertTrue(model.canSend, "libtacky sends it after the join presence")
    }

    func testTheComposersGateAndTheSendAgree() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        XCTAssertFalse(model.isOnline)
        XCTAssertNil(model.gate, "offline: the sends wait")
        XCTAssertTrue(model.canSend)
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await eventually { model.isOnline }
        transport.emit("muc", "Presence", args(["nick": "me", "occupant": ["nick": "me", "role": "visitor", "affiliation": "none"]]))
        await eventually { model.state.me.role == "visitor" }
        XCTAssertEqual(model.gate?.kind, .visitor)
        XCTAssertFalse(model.canSend)
    }

    func testTheChatRowAndTypingAndAuthors() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "item": ["jid": "team@conf.example.org?join", "kind": "muc", "name": "Renamed", "room_state": "error", "room_reason": "forbidden"]])
        await eventually { model.title == "Renamed" }
        XCTAssertEqual(model.state.presence, .joined, "we are in: a stale error word on the row does not put us out")

        transport.emit("message", "ChatState", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "nick": "ann", "state": "composing"])
        await eventually { model.subtitle == "ann is typing" }
        transport.emit("message", "ChatState", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "nick": "ann", "state": "paused"])
        await eventually { model.state.typing.isEmpty }

        transport.emit("author", "Changed", ["acc": "me@example.org", "chat": "team@conf.example.org?join", "from": "team@conf.example.org/ann", "name": "Anna"])
        await eventually { model.authors.names["team@conf.example.org/ann"] == "Anna" }

        transport.emit("chatlist", "Remove", ["acc": "me@example.org", "jid": "team@conf.example.org?join"])
        await eventually { model.entry == nil }
    }

    func testCaptchaForThisRoomOnly() async throws {
        let (model, transport, _) = try await makeModel()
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
        let (model, transport, _) = try await makeModel(refuse: ["captcha.answer": "not-acceptable"])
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

    func testASwipedAwayCaptchaWaitsBehindTheGate() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("muc", "Left", args(["nick": "me"]))
        transport.emit("captcha", "Challenge", ["acc": "me@example.org", "id": "c", "from": "team@conf.example.org", "about": "", "text": "", "known": true, "form": ["fields": []], "media": [:]])
        await eventually { model.captcha != nil }
        XCTAssertFalse(model.isCaptchaHidden, "the sheet is up")
        model.hideCaptcha()
        XCTAssertNotNil(model.captcha, "put away, not cancelled")
        XCTAssertTrue(model.isCaptchaHidden, "the gate's Verify… brings it back")
        await settle()
        XCTAssertNil(transport.last("captcha", "cancel"))
        model.showCaptcha()
        XCTAssertFalse(model.isCaptchaHidden)

        transport.emit("muc", "Joined", args(["nick": "me"]))
        await eventually { model.captcha == nil }
        XCTAssertFalse(model.isCaptchaHidden, "the room let us in anyway: the challenge goes")
    }

    func testARoomDestroyedWhileClosedOffersRemoveNotJoin() async throws {
        let destroyed = DestroyedRooms()
        destroyed.apply(.destroyed(room: "team@conf.example.org", altRoom: "new@conf.example.org", reason: "moved"), account: "me@example.org")
        let (model, transport, _) = try await makeModel(refuse: ["muc.occupants": "x", "muc.my_role": "x"], destroyed: destroyed)
        await model.start()
        XCTAssertEqual(model.gate?.kind, .destroyed(altRoom: "new@conf.example.org"))
        XCTAssertEqual(model.subtitle, "This group was deleted")

        let alt = await model.joinAltRoom()
        XCTAssertEqual(alt?.rawValue, "new@conf.example.org")
        await settle()
        XCTAssertEqual(transport.last("bookmarks", "item")?.args["jid"], "new@conf.example.org")

        await model.removeDestroyed()
        await settle()
        XCTAssertEqual(transport.last("bookmarks", "remove")?.args["jid"], "team@conf.example.org")
        XCTAssertEqual(transport.last("chatlist", "close")?.args["jid"], "team@conf.example.org?join", "the chat leaves the list, its history kept")
        XCTAssertTrue(model.didForget)
    }

    func testARefusedInvitationIsToldOnce() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("muc", "InviteFailed", args(["to": "bob@example.org", "error": "not-allowed", "text": ""]))
        await eventually { model.toast != nil }
        XCTAssertEqual(model.toast, "Could not invite bob@example.org: This group does not let you invite people")
    }

    func testNoticesBecomeToastsOnce() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("muc", "Decline", args(["from": "bob@example.org", "reason": "busy"]))
        await eventually { model.toast != nil }
        XCTAssertEqual(model.toast, "bob declined the invitation. busy")
        model.toast = nil
        transport.emit("muc", "Subject", args(["nick": "ann", "subject": "News"]))
        await eventually { model.toast != nil }
        XCTAssertEqual(model.toast, "ann changed the topic")
    }

    func testABanReloadsTheMemberList() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        let before = transport.calls("muc", "members").count
        transport.emit("muc", "Banned", args(["nick": "ann"]))
        await eventually { transport.calls("muc", "members").count > before }
        await eventually { !model.state.stale.contains(.members) }
    }

    func testReconnectReloads() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        XCTAssertFalse(model.isOnline)
        let before = transport.calls("muc", "room_info").count
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await eventually { model.isOnline }
        await eventually { transport.calls("muc", "room_info").count > before }
    }
}

// MARK: Bursts and re-reads

extension RoomViewModelTests {
    func testAPresenceBurstIsDrawnOnceNotPerPresence() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        await settle()
        var publishes = 0
        let watch = model.objectWillChange.sink { _ in publishes += 1 }
        defer { watch.cancel() }
        for index in 0 ..< 40 {
            transport.emit("muc", "Presence", args(["nick": .string("guest\(index)"), "occupant": ["nick": .string("guest\(index)"), "role": "participant"]]))
        }
        await eventually { model.state.occupants.count == 42 }
        try await Task.sleep(for: RoomViewModel.steadyGap * 2)
        XCTAssertGreaterThanOrEqual(publishes, 1, "the burst is drawn")
        XCTAssertLessThanOrEqual(publishes, 4, "a frame after the first, then at most every 250 ms: \(publishes)")
    }

    func testOurOwnStandingIsDrawnAtOnce() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        await settle()
        var publishes = 0
        let watch = model.objectWillChange.sink { _ in publishes += 1 }
        defer { watch.cancel() }
        transport.emit("muc", "Presence", args(["nick": "me", "occupant": ["nick": "me", "role": "visitor", "affiliation": "owner"]]))
        await eventually { model.state.me.role == "visitor" }
        XCTAssertGreaterThanOrEqual(publishes, 1, "published with the change, not after a wait")
    }

    func testTheMemberSectionsAreWorkedOutOncePerChange() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        let builds = model.sectionBuilds
        let sections = model.memberSections()
        XCTAssertEqual(sections.map(\.section), RoomPresentation.memberSections(model.state, query: "").map(\.section))
        _ = model.memberSections()
        _ = model.memberRows
        XCTAssertEqual(model.sectionBuilds, builds + 1, "the page, the card and the info page share one")
        _ = model.memberSections(query: "an")
        XCTAssertEqual(model.sectionBuilds, builds + 2, "another query is another list")
        transport.emit("muc", "Presence", args(["nick": "bob", "occupant": ["nick": "bob", "role": "participant"]]))
        await eventually { model.state.occupants["bob"] != nil }
        let drawn = model.sectionBuilds
        // The page holds its list until the burst is drawn, then works it out again, once.
        await eventually { model.memberRows.contains { $0.nick == "bob" } }
        XCTAssertEqual(model.sectionBuilds, drawn + 1, "a change is never answered from the old list once drawn")
    }

    func testAnEventDuringTheSubscriptionReadIsKept() async throws {
        let (model, transport, _) = try await makeModel(affiliation: "member", membersOnly: false)
        await model.start()
        XCTAssertNil(model.state.members)
        let held = HeldAnswer()
        let answers = transport.onSend
        transport.onSend = { frame in
            if frame.module == "mucsub", frame.method == "subscribed", let token = frame.token {
                held.token = token
                return
            }
            answers?(frame)
        }
        transport.emit("mucsub", "Changed", args([:]))
        await eventually { held.token != nil }
        // While the room is asked, the member list comes in.
        await model.loadMembers()
        XCTAssertEqual(model.state.members?.count, 2)
        transport.answer(try XCTUnwrap(held.token), true)
        await eventually { !model.state.stale.contains(.subscription) }
        XCTAssertEqual(model.state.subscription, "me")
        XCTAssertEqual(model.state.members?.count, 2, "the answer does not put back the state from before it")
    }

    func testARefusedMemberListIsNotAskedOnEveryPresence() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        XCTAssertNotNil(model.state.members)
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            if frame.module == "muc", frame.method == "members", let token = frame.token {
                transport?.fail(token, "forbidden")
                return
            }
            answers?(frame)
        }
        let before = transport.calls("muc", "members").count
        transport.emit("muc", "Banned", args(["nick": "ann"]))
        await eventually { transport.calls("muc", "members").count == before + 1 }
        for index in 0 ..< 5 {
            transport.emit("muc", "Presence", args(["nick": .string("p\(index)"), "occupant": ["nick": .string("p\(index)")]]))
        }
        await eventually { model.state.occupants["p4"] != nil }
        await settle()
        XCTAssertEqual(transport.calls("muc", "members").count, before + 1, "the refusal waits before it is asked again")
        XCTAssertTrue(model.state.stale.contains(.members))
    }

    func testANicksColourIsAskedForOnce() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        func asksForBob() -> Int {
            transport.calls("color", "batch").filter { $0.args["nicks"].arrayValue.contains("bob") }.count
        }
        for show in ["away", "xa", "dnd"] {
            transport.emit("muc", "Presence", args(["nick": "bob", "occupant": ["nick": "bob", "show": .string(show)]]))
            await eventually { model.state.occupants["bob"]?.show == show }
            await settle()
        }
        XCTAssertEqual(asksForBob(), 1, "a nick the server gave no colour is not asked again per presence")
    }
}

/// An answer the test sends when it is ready.
private final class HeldAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var held: JSONValue?

    var token: JSONValue? {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}

// MARK: Actions

extension RoomViewModelTests {
    func testActionsAndTheirRefusals() async throws {
        let (model, transport, _) = try await makeModel(refuse: ["muc.kick": "not-allowed"])
        await model.start()
        await model.perform(.makeModerator, nick: "ann", jid: "")
        XCTAssertEqual(transport.last("muc", "role")?.args["role"], "moderator")
        XCTAssertNil(model.lastError)
        await model.perform(.kick, nick: "ann", jid: "", reason: "bye")
        XCTAssertEqual(model.lastError, "not-allowed")
        XCTAssertFalse(model.isWorking)
    }

    func testEncryptionSwitchShowsTheRefusalAndRereads() async throws {
        let (model, transport, _) = try await makeModel(refuse: ["omemo.set_enabled": "not eligible: anonymous"])
        await model.start()
        let reads = transport.calls("omemo", "room_status").count
        await model.setEncryption(true)
        XCTAssertEqual(model.lastError, "not eligible: anonymous")
        XCTAssertEqual(transport.calls("omemo", "room_status").count, reads + 1, "the status is read again either way")
    }

    func testNotificationModeIsTheRowsLevel() async throws {
        // BUG_89_room_unmute_keeps_muted: Group info said "All messages" from the
        // bookmark while the row stayed muted; it now shows and sets the row's.
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "team@conf.example.org?join", "item": [
            "jid": "team@conf.example.org?join", "kind": "muc", "name": "Team chat", "muted": "1", "notify": "mentions"
        ]])
        await eventually { model.notificationMode == .mentions }
        await model.setNotificationMode(.all)
        XCTAssertEqual(transport.last("notify", "set")?.args["muted"], "0", "every message: unmuted, not chats unmute")
        XCTAssertEqual(transport.last("notify", "set")?.args["chat"], "team@conf.example.org?join")
        await model.setNotificationMode(.mentions)
        XCTAssertEqual(transport.last("chats", "unmute")?.args["jid"], "team@conf.example.org?join", "a room's default")
        await model.setNotificationMode(.none)
        XCTAssertEqual(transport.last("chats", "mute")?.args["until"], "never")
    }

    func testFollowingOnAServerWithoutMucSub() async throws {
        let (model, transport, _) = try await makeModel(mucsub: false)
        await model.start()
        await model.setFollowed(true)
        XCTAssertNotNil(model.lastError)
        XCTAssertNil(transport.last("mucsub", "subscribe"))
        XCTAssertNil(model.state.subscription)
    }

    func testFollowingAndUnfollowing() async throws {
        let (model, transport, _) = try await makeModel(mucsub: true)
        await model.start()
        await model.setFollowed(true)
        XCTAssertEqual(model.state.subscription, "me")
        XCTAssertEqual(transport.last("mucsub", "subscribe")?.args["nick"], "me")
        await model.setFollowed(false)
        XCTAssertNil(model.state.subscription)
        XCTAssertNotNil(transport.last("mucsub", "unsubscribe"))
    }

    func testLeaveForgetsAndUnfollows() async throws {
        let (model, transport, _) = try await makeModel(mucsub: true)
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
        let (model, transport, _) = try await makeModel(refuse: ["muc.destroy_room": "forbidden"])
        await model.start()
        await model.destroy(reason: "x")
        XCTAssertFalse(model.didForget)
        XCTAssertEqual(model.lastError, "forbidden")
        XCTAssertNil(transport.last("bookmarks", "remove"))
    }

    func testRejoinPicksTheRightCall() async throws {
        let (model, transport, _) = try await makeModel()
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
        let (model, transport, _) = try await makeModel(refuse: ["muc.affiliation": "forbidden"])
        await model.start()
        let failed = await model.invite(["bob@example.org"])
        XCTAssertEqual(failed, ["bob@example.org": "forbidden"])
        await settle()
        XCTAssertNil(transport.last("muc", "invite"))
    }

    func testNickChangeIgnoresBlanksAndTheSameNick() async throws {
        let (model, transport, _) = try await makeModel()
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
        let (model, transport, _) = try await makeModel()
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
        let (model, transport, _) = try await makeModel()
        await model.start()
        XCTAssertTrue(model.authors.canModerate, "a moderator in a room with XEP-0425")
        transport.emit("muc", "Presence", args(["nick": "me", "occupant": ["nick": "me", "role": "participant", "affiliation": "member"]]))
        await eventually { !model.authors.canModerate }
        XCTAssertFalse(model.state.abilities.canModerateMessages)
        transport.emit("muc", "NickChanged", args(["oldNick": "me", "newNick": "me2", "self": true]))
        await eventually { model.state.me.nick == "me2" }
    }

    // MARK: Group calls

    func testStartingACallAndAFailedStart() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        let started = await model.startCall(video: false)
        XCTAssertTrue(started)
        XCTAssertEqual(transport.last("groupcall", "start")?.args["chat"], "team@conf.example.org")

        let (failing, _, _) = try await makeModel(refuse: ["groupcall.start": "offline"])
        await failing.start()
        let failed = await failing.startCall(video: true)
        XCTAssertFalse(failed)
        XCTAssertEqual(failing.lastError, "offline")
    }

    func testACallThatCannotBeEncryptedAsksAndGoesUnencryptedOnlyOnTheYes() async throws {
        let refusal = "the contact's client cannot encrypt a call, and it does not go unencrypted unless you allow it"
        let (model, transport, _) = try await makeModel(refuse: ["groupcall.start": refusal])
        await model.start()
        let started = await model.startCall(video: true)
        XCTAssertFalse(started)
        XCTAssertNil(model.lastError, "a question, not an error")
        XCTAssertEqual(model.clearCallAsk, .start(video: true))
        XCTAssertEqual(transport.last("groupcall", "start")?.args["allow_clear"], .null)
        await model.callWithoutEncryption()
        XCTAssertEqual(transport.last("groupcall", "start")?.args["allow_clear"], 1)
        XCTAssertNil(model.clearCallAsk)
    }

    func testAnUnsealedLegInACallOfThreeAsksAndTheYesDialsItAgain() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("groupcall", "Joined", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        transport.emit("groupcall", "Changed", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org", "active": true, "count": 3, "joined": true])
        await eventually { model.state.call.count == 3 }
        transport.emit("groupcall", "Warning", ["acc": "me@example.org", "jid": "call@conf.example.org", "reason": "unsealed", "code": "unsealed", "nick": "dino"])
        await eventually { model.clearLegAsk == "dino" }
        await model.allowClearInCall()
        let join = try XCTUnwrap(transport.last("groupcall", "join"))
        XCTAssertEqual(join.args["jid"], "call@conf.example.org")
        XCTAssertEqual(join.args["allow_clear"], 1)
        XCTAssertEqual(join.args["in_call"], 1)
        XCTAssertNil(model.clearLegAsk)
    }

    func testALiveOneToOneCallHoldsTheLine() async throws {
        let (model, transport, audio) = try await makeModel()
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
        let (model, _, _) = try await makeModel()
        await model.start()
        model.lastError = "an old refusal still on screen"
        let started = await model.startCall(video: false)
        XCTAssertTrue(started)
        await model.destroy(reason: nil)
        XCTAssertTrue(model.didForget, "judged by the call's own answer")
    }

    func testTheCallsEventsFoldIntoTheRoom() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("groupcall", "Started", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        transport.emit("groupcall", "Joined", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        await eventually { model.state.call.joined }
        XCTAssertEqual(model.state.call.room, "call@conf.example.org")
        transport.emit("groupcall", "Left", ["acc": "me@example.org", "jid": "call@conf.example.org", "reason": "disconnected"])
        await eventually { !model.state.call.joined }
    }

    func testJoiningAndLeavingTheCallUseItsOwnRoom() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("groupcall", "Changed", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org", "active": true, "count": 2, "joined": false])
        await eventually { model.state.call.active }
        await model.joinCall(video: false)
        XCTAssertEqual(transport.last("groupcall", "join")?.args["jid"], "call@conf.example.org")
        await model.leaveCall()
        XCTAssertEqual(transport.last("groupcall", "leave")?.args["jid"], "call@conf.example.org")
    }

    func testAHostedCallSurvivesAReload() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("groupcall", "Joined", ["acc": "me@example.org", "jid": "call@conf.example.org", "chat": "team@conf.example.org"])
        await eventually { model.state.call.joined }
        await model.reload()
        XCTAssertEqual(model.state.call.room, "call@conf.example.org", "the room's own status does not know a hosted call")
        XCTAssertTrue(model.state.call.joined)
    }

    func testLeavingWithNoCallSendsNothing() async throws {
        let (model, transport, _) = try await makeModel()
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
        let (model, transport, _) = try await makeModel()
        await model.start()
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "team@conf.example.org/ann", "item": ["jid": "team@conf.example.org/ann", "name": "ann (PM)"]])
        transport.emit("chatlist", "Remove", ["acc": "me@example.org", "jid": "team@conf.example.org/ann"])
        await settle()
        await settle()
        XCTAssertEqual(model.title, "Team chat")
        XCTAssertNotNil(model.entry)
    }

    func testAMemberInvitesWithoutNamingMembers() async throws {
        let (model, transport, _) = try await makeModel(affiliation: "member")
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
        let authors = RoomAuthorsModel(room: "team@conf.example.org")
        XCTAssertEqual(authors.letterKey(forNick: "ann"), authors.letterKey(forNick: "ann"))
        XCTAssertNotEqual(authors.letterKey(forNick: "ann"), authors.letterKey(forNick: "bob"))
        XCTAssertEqual(authors.letterKey(forNick: "Анна с пробелом")?.domain, "conf.example.org", "any nick makes a valid key")
        XCTAssertNotNil(RoomAuthorsModel().letterKey(forNick: "x"), "even without a room")
    }

    func testStopIsCounted() async throws {
        let (model, transport, _) = try await makeModel()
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
