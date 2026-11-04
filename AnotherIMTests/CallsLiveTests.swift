import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A `calls history` row: a call logged in a chat.
private func callRow(_ stamp: Int64, chat: String, state: String = "ended", direction: String = "out", video: Bool = false, duration: Int64 = 0) -> JSONValue {
    .object([
        "timestamp": .number(Double(stamp)), "chat_jid": .string(chat),
        "content": .object([
            "type": "call", "state": .string(state), "direction": .string(direction), "video": .bool(video), "duration_ms": .number(Double(duration))
        ])
    ])
}

/// `CallsClient.live`: the history and its changes, the contacts to call,
/// the call as `CallsModel` holds it, the group call from its events, and
/// each control.
@MainActor
final class CallsLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }

    private func expectError<T>(_ work: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async -> XMPPError? {
        do {
            _ = try await work()
            XCTFail("expected an error", file: file, line: line)
            return nil
        } catch {
            return error as? XMPPError
        }
    }

    func testTheHistoryIsEveryEnabledAccountsCallsNamedFromTheRoster() async throws {
        let answers = Answers()
        answers.set("roster get") { frame in
            frame.args["acc"].stringValue == "me@example.org" ? [["jid": "alice@example.org", "name": "  Alice  "]] : []
        }
        answers.set("calls history") { frame in
            frame.args["acc"].stringValue == "me@example.org"
                ? .array([
                    callRow(30, chat: "alice@example.org", duration: 61_500),
                    callRow(10, chat: "bob@example.org", state: "missed", direction: "in", video: true),
                    callRow(25, chat: ""), ["timestamp": 26, "chat_jid": "alice@example.org", "content": ["type": "text"]]
                ])
                : .array([callRow(20, chat: "carol@example.com", state: "weird")])
        }
        let (env, transport, _) = try await liveEnvironment(accounts: [me, "work@example.com", "off@example.net"], answers)
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(frame.args["acc"].stringValue != "off@example.net")])
        }
        _ = try await env.reloadAccounts()
        let client = CallsClient.live(env)

        let page = try await client.history(nil)
        XCTAssertEqual(page.map(\.key), [30, 20, 10], "newest first across the accounts; no chat, no call: no row")
        XCTAssertEqual(page.map(\.name), ["Alice", "carol", "bob"], "the roster's name, else the local part")
        XCTAssertEqual(page.map(\.id), ["me@example.org 30", "work@example.com 20", "me@example.org 10"])
        XCTAssertEqual(page.first?.peer, alice)
        XCTAssertEqual(page.first?.log, CallLog(outcome: .ended, outgoing: true, video: false, duration: 61.5))
        XCTAssertEqual(page.last?.log, CallLog(outcome: .missed, outgoing: false, video: true, duration: 0))
        XCTAssertEqual(page[1].log.outcome, .ended, "an unknown state is an ended call")
        XCTAssertFalse(transport.calls("calls", "history").contains { $0.args["acc"].stringValue == "off@example.net" }, "a disabled account is left out")
        XCTAssertEqual(transport.args("calls", "history")["limit"].intValue, 50)

        _ = try await client.history(page.last)
        XCTAssertEqual(transport.args("calls", "history")["before"].int64Value, 10)

        answers.refuse("calls history", "locked")
        let error = await expectError { try await client.history(nil) }
        XCTAssertEqual(error, XMPPError(.backend, "locked"))
    }

    func testTheHistoryChangesOnACallARosterChangeAndAReadyConnection() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(CallsClient.live(env).historyChanges())
        defer { changes.stop() }
        await settle()

        transport.emit("message", "New", acc: me, ["jid": "alice@example.org", "message": ["timestamp": 1, "content": ["type": "text"]]])
        transport.emit("conn", "State", acc: me, ["state": "connecting"])
        transport.emit("message", "New", acc: me, ["jid": "alice@example.org", "message": callRow(2, chat: "alice@example.org")])
        transport.emit("conn", "State", acc: me, ["state": "connected"])
        transport.emit("roster", "Changed", acc: me, ["jid": "alice@example.org"])
        await waitUntil { await changes.values.count >= 3 }
        await settle()
        XCTAssertEqual(changes.values.count, 3, "a text and a connection not ready change nothing")
    }

    func testACallIsDeletedFromTheHistoryByItsStamp() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = CallsClient.live(env)
        let item = CallItem(id: "x", peer: alice, name: "Alice", date: Date(), log: CallLog(outcome: .ended, outgoing: true), key: 42)

        try await client.delete(item)
        let args = transport.args("calls", "hide")
        XCTAssertEqual(args["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(args["timestamp"].int64Value, 42)

        answers.refuse("calls hide", "item-not-found")
        let error = await expectError { try await client.delete(item) }
        XCTAssertEqual(error, XMPPError(.backend, "item-not-found"))
    }

    func testTheContactsToCallAreTheRostersWithoutUsOrTheBlocked() async throws {
        let answers = Answers()
        answers["roster get"] = [
            ["jid": "alice@example.org", "name": "Alice"], ["jid": "me@example.org", "name": "Me"], ["jid": "spam@example.net"]
        ]
        answers["blocking list"] = ["spam@example.net"]
        let (env, _, _) = try await liveEnvironment(accounts: [me, "off@example.net"], answers)
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(frame.args["acc"].stringValue == "me@example.org")])
        }

        let hits = await CallsClient.live(env).contacts()
        XCTAssertEqual(hits, [ContactHit(id: alice, name: "Alice")])

        answers.refuse("account list")
        let none = await CallsClient.live(env).contacts()
        XCTAssertEqual(none, [])
    }

    func testACallToARoomOrToOurselvesIsNotPlacedAndABlockedOneSaysWhy() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "club@conference.example.org?join", "groupchat": true]]
        answers["blocking list"] = ["spam@example.net"]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = CallsClient.live(env)
        XCTAssertNil(client.state().notice)

        client.start(ChatID(account: me, jid: "club@conference.example.org"), false)
        client.start(ChatID(account: me, jid: me), false)
        client.start(ChatID(account: me, jid: "not an address"), false)
        await settle()
        XCTAssertNil(client.state().notice)

        client.start(ChatID(account: me, jid: "spam@example.net"), true)
        await waitUntil { @MainActor in client.state().notice != nil }
        XCTAssertEqual(client.state().notice?.kind, .notPlaced)
        XCTAssertFalse(client.state().notice?.text.isEmpty ?? true)
        XCTAssertTrue(transport.calls("calls", "start").isEmpty, "none of them reaches the backend")

        try await client.perform(.dismissNotice)
        XCTAssertNil(client.state().notice)
    }

    func testEachControlWithNoCallChangesNothing() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = CallsClient.live(env)
        for action: CallAction in [.accept, .decline, .hangUp, .callAgain, .close, .mute, .speaker, .camera, .switchCamera, .dismissNotice, .leaveGroup] {
            try await client.perform(action)
        }
        await settle()
        XCTAssertEqual(client.state(), CallsState())
        XCTAssertTrue(transport.sentMethods.filter { $0.hasPrefix("calls ") || $0.hasPrefix("groupcall ") }.isEmpty)
        _ = CallVideo.liveView(env)(.local)
        _ = CallVideo.liveView(env)(.remote)
    }

    func testTheGroupCallFollowsItsEvents() async throws {
        let room = "club-call@conference.example.org"
        let answers = Answers()
        answers["groupcall participants"] = [
            ["nick": "bob", "jid": "bob@example.org/x", "state": "active", "video": true],
            ["nick": "carol", "state": "connecting", "preparing": false]
        ]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = CallsClient.live(env)
        let states = Collected(client.stateChanges())
        defer { states.stop() }
        XCTAssertNil(client.state().group, "listening from the first read")
        await settle()

        transport.emit("groupcall", "Joined", acc: me, ["jid": .string(room), "chat": "club@conference.example.org"])
        await waitUntil { @MainActor in client.state().group?.participants.count == 2 }
        let group = try XCTUnwrap(client.state().group)
        XCTAssertEqual(group.chat, ChatID(account: me, jid: "club@conference.example.org"))
        XCTAssertEqual(group.room, room)
        XCTAssertEqual(group.participants.map(\.nick), ["bob", "carol"])
        XCTAssertEqual(group.participants.first?.video, true)
        XCTAssertEqual(group.participants.first?.leg, .connected)
        XCTAssertFalse(group.muted)
        XCTAssertTrue(group.speaker)
        await waitUntil { await !states.values.isEmpty }

        transport.clear()
        transport.emit("groupcall", "PeerJoined", acc: me, ["jid": "other@conference.example.org", "nick": "x"])
        transport.emit("groupcall", "PeerLeft", acc: me, ["jid": .string(room), "nick": "carol"])
        transport.emit("groupcall", "Changed", acc: me, ["jid": .string(room), "count": 1])
        transport.emit("groupcall", "Warning", acc: me, ["jid": .string(room), "reason": "x"])
        await waitUntil { transport.calls("groupcall", "participants").count == 2 }
        await settle()
        XCTAssertEqual(transport.calls("groupcall", "participants").count, 2, "another room's peer asks nothing")

        try await client.perform(.camera)
        XCTAssertEqual(transport.args("groupcall", "set_video")["on"].boolValue, true)
        XCTAssertEqual(client.state().group?.cameraOn, true)
        try await client.perform(.mute)
        try await client.perform(.speaker)
        try await client.perform(.leaveGroup)
        XCTAssertEqual(transport.args("groupcall", "leave")["jid"].stringValue, room)

        transport.emit("groupcall", "Left", acc: me, ["jid": "other@conference.example.org"])
        await settle()
        XCTAssertNotNil(client.state().group, "another call's end is not ours")
        transport.emit("groupcall", "Left", acc: me, ["jid": .string(room), "reason": "left"])
        await waitUntil { @MainActor in client.state().group == nil }

        transport.emit("groupcall", "Joined", acc: me, ["jid": .string(room)])
        await waitUntil { @MainActor in client.state().group != nil }
        XCTAssertEqual(client.state().group?.chat.jid, room, "no chat: the call's room")
        transport.emit("storage", "Locked", ["reason": "timeout"])
        await waitUntil { @MainActor in client.state().group == nil }
    }

    func testARefusedGroupCallControlSaysWhy() async throws {
        let room = "club-call@conference.example.org"
        let (env, transport, answers) = try await liveEnvironment()
        let client = CallsClient.live(env)
        _ = client.state()
        await settle()
        answers.refuse("groupcall participants")
        transport.emit("groupcall", "Joined", acc: me, ["jid": .string(room), "chat": "club@conference.example.org"])
        await waitUntil { @MainActor in client.state().group != nil }
        XCTAssertEqual(client.state().group?.participants, [], "unread participants: none shown")

        answers.refuse("groupcall set_video", "no camera")
        let camera = await expectError { try await client.perform(.camera) }
        XCTAssertEqual(camera, XMPPError(.backend, "no camera"))
        XCTAssertEqual(client.state().group?.cameraOn, false)
        answers.refuse("groupcall leave", "gone")
        let leave = await expectError { try await client.perform(.leaveGroup) }
        XCTAssertEqual(leave, XMPPError(.backend, "gone"))
    }

    func testAnOutgoingCallIsShownAndItsControlsReachTheModel() async throws {
        let answers = Answers()
        answers["roster get"] = [["jid": "alice@example.org", "name": "Alice"]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let calls = try XCTUnwrap(env.calls)
        calls.start()
        let client = CallsClient.live(env)
        let states = Collected(client.stateChanges())
        defer { states.stop() }
        await settle()

        transport.emit("calls", "Outgoing", acc: me, ["sid": "s1", "to": "alice@example.org/phone"])
        await waitUntil { @MainActor in client.state().call != nil }
        var call = try XCTUnwrap(client.state().call)
        XCTAssertEqual(call.id, "s1")
        XCTAssertEqual(call.peer, alice)
        XCTAssertEqual(call.name, "Alice")
        XCTAssertTrue(call.outgoing)
        XCTAssertEqual(call.phase, .calling)
        XCTAssertNil(call.omemoTrust)
        XCTAssertNil(call.outcome)
        await waitUntil { await !states.values.isEmpty }

        transport.emit("calls", "Ringing", acc: me, ["sid": "s1"])
        await waitUntil { @MainActor in client.state().call?.phase == .ringing }
        transport.emit("calls", "Active", acc: me, ["sid": "s1"])
        transport.emit("calls", "Security", acc: me, ["sid": "s1", "encryption": "omemo", "trust": "trusted", "sas_emoji": ["🐶", "🐱"], "sas_names": ["Dog"]])
        transport.emit("calls", "Warning", acc: me, ["sid": "s1", "reason": "poor network"])
        await waitUntil { @MainActor in client.state().call?.warning == "poor network" }
        call = try XCTUnwrap(client.state().call)
        XCTAssertEqual(call.phase, .connected)
        XCTAssertNotNil(call.connectedAt)
        XCTAssertEqual(call.omemoTrust, "trusted")
        XCTAssertEqual(call.sas, [OngoingCall.Emoji(emoji: "🐶", name: "Dog"), OngoingCall.Emoji(emoji: "🐱", name: "")])

        try await client.perform(.accept)
        try await client.perform(.decline)
        try await client.perform(.mute)
        XCTAssertEqual(client.state().call?.muted, true)
        try await client.perform(.speaker)
        try await client.perform(.camera)
        try await client.perform(.switchCamera)
        XCTAssertEqual(client.state().call?.cameraOn, false, "an audio call has no camera")

        try await client.perform(.hangUp)
        await waitUntil { @MainActor in client.state().call?.isOver == true }
        await waitUntil { transport.sentMethods.contains("calls hangup") }
        try await client.perform(.close)
        XCTAssertNil(client.state().call)
    }

    func testAFailedCallEndsAndCallingAgainAsksTheModel() async throws {
        let answers = Answers()
        answers["blocking list"] = ["alice@example.org"]
        let (env, transport, _) = try await liveEnvironment(answers)
        try XCTUnwrap(env.calls).start()
        let client = CallsClient.live(env)
        await settle()

        transport.emit("calls", "Outgoing", acc: me, ["sid": "s2", "to": "alice@example.org"])
        await waitUntil { @MainActor in client.state().call?.id == "s2" }
        XCTAssertEqual(client.state().call?.name, "alice@example.org", "no roster name: the address")
        transport.emit("calls", "Failed", acc: me, ["sid": "s2", "reason": "busy"])
        await waitUntil { @MainActor in client.state().call?.phase == .failed }
        XCTAssertEqual(client.state().call?.outcome, .failed)
        XCTAssertEqual(client.state().call?.reason, "busy")

        try await client.perform(.callAgain)
        await waitUntil { @MainActor in client.state().notice != nil }
        XCTAssertNil(client.state().call, "the old call goes; a blocked contact is not called again")
        XCTAssertTrue(transport.calls("calls", "start").isEmpty)

        transport.emit("calls", "Outgoing", acc: me, ["sid": "s3", "to": "alice@example.org"])
        await waitUntil { @MainActor in client.state().call?.id == "s3" }
        transport.emit("calls", "Ended", acc: me, ["sid": "s3", "outcome": "something new"])
        await waitUntil { @MainActor in client.state().call?.phase == .ended }
        XCTAssertEqual(client.state().call?.outcome, .ended, "an outcome not known is an ended call")
        try await client.perform(.close)
        XCTAssertNil(client.state().call)
    }
}
