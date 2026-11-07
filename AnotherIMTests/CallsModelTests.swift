import AVFoundation
import CallKit
import Foundation
import XCTest
@testable import AnotherIM

/// What the backend answers, by `"module method"`; `null` for the rest.
private final class Replies: @unchecked Sendable {
    private let lock = NSLock()
    private var table: [String: JSONValue] = [:]

    subscript(_ method: String) -> JSONValue {
        get { lock.withLock { table[method] ?? .null } }
        set { lock.withLock { table[method] = newValue } }
    }
}

/// A `calls list` row.
private func callRow(
    _ sid: String, peer: String = "alice@example.org", direction: String = "outgoing", state: String = "active", extra: [String: JSONValue] = [:]
) -> JSONValue {
    var row: [String: JSONValue] = ["sid": .string(sid), "peer": .string(peer), "direction": .string(direction), "state": .string(state)]
    for (key, value) in extra { row[key] = value }
    return .object(row)
}

/// `CallsModel` over the backend's `calls` events and rows, and over
/// CallKit's actions as the system would deliver them (made here and handed
/// to `CallKitController`'s delegate methods): a call recovered on `ready`
/// and the one the backend lost, the in-call controls, each way a call ends
/// and what it is called, the incoming calls refused before CallKit hears of
/// them, and the CallKit actions and failed transactions (an action made
/// here belongs to no transaction, so its fulfilment is not observable;
/// what the model does with it is). No call here is
/// answered (that asks for the microphone) or reported incoming to CallKit.
@MainActor
final class CallsModelTests: XCTestCase {
    private let me = "me@example.org"
    /// The provider CallKit's callbacks name; the controller's own is private.
    private let provider = CXProvider(configuration: CXProviderConfiguration())

    private struct Fixture {
        let model: CallsModel
        let transport: FakeTransport
        let callKit: CallKitController
        let replies: Replies
    }

    override func tearDown() async throws {
        provider.invalidate()
        try await super.tearDown()
    }

    private func makeModel() async throws -> Fixture {
        let (runtime, transport) = try await makeRuntime()
        let replies = Replies()
        replies["roster get"] = [["jid": "alice@example.org", "name": " Alice "]]
        transport.answerRequests { replies["\($0.module) \($0.method)"] }
        let callKit = CallKitController()
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit)
        model.start()
        model.start()
        addTeardownBlock { @MainActor in await model.stop() }
        await settle()
        return Fixture(model: model, transport: transport, callKit: callKit, replies: replies)
    }

    /// The rows `calls list` answers, read on the account's next `ready`.
    private func recover(_ fixture: Fixture, _ rows: [JSONValue]) {
        fixture.replies["calls list"] = .array(rows)
        fixture.transport.emit("conn", "State", acc: me, ["state": "connected"])
    }

    /// A call the backend still has, taken up on `ready`.
    private func recovered(_ fixture: Fixture, _ row: JSONValue) async throws -> ActiveCall {
        recover(fixture, [row])
        let sid = row["sid"].stringValue
        await waitUntil { @MainActor in fixture.model.activeCall?.id == sid }
        return try XCTUnwrap(fixture.model.activeCall)
    }

    private func sent(_ fixture: Fixture, _ method: String) -> JSONValue {
        fixture.transport.args("calls", method)
    }

    // MARK: - The words CallKit is told

    func testCallKitIsToldTheEndAsTheOtherSideSawIt() {
        let cases: [(CallOutcome, CallDirection, CXCallEndedReason)] = [
            (.ended, .incoming, .remoteEnded), (.declined, .incoming, .declinedElsewhere), (.declined, .outgoing, .remoteEnded),
            (.missed, .incoming, .unanswered), (.unanswered, .outgoing, .unanswered),
            (.otherDevice, .incoming, .answeredElsewhere), (.otherDevice, .outgoing, .remoteEnded),
            (.failed, .outgoing, .failed), (.unknown, .incoming, .failed)
        ]
        for (outcome, direction, reason) in cases {
            XCTAssertEqual(CallsModel.callKitReason(outcome, direction: direction), reason, "\(outcome) \(direction)")
        }
    }

    func testARowsLifecycleWordIsTheAppsState() {
        func state(_ direction: String, _ word: String, ringing: Bool = false) -> CallState {
            CallsModel.seededState(CallRow(["direction": .string(direction), "state": .string(word), "peer_ringing": .bool(ringing)]))
        }
        XCTAssertEqual(state("outgoing", "proposed"), .calling)
        XCTAssertEqual(state("outgoing", "proposed", ringing: true), .ringing)
        XCTAssertEqual(state("in", "ringing"), .incoming)
        XCTAssertEqual(state("outgoing", "ringing"), .ringing)
        XCTAssertEqual(state("incoming", "active"), .connected)
        XCTAssertEqual(state("incoming", "proceeded"), .connecting)
    }

    // MARK: - Recovered calls and the controls

    func testALiveCallTheBackendStillHasIsShownWithItsSecurity() async throws {
        let fixture = try await makeModel()
        let call = try await recovered(fixture, callRow("s1", peer: "alice@example.org/phone", extra: [
            "video_local": true, "encryption": "omemo", "omemo_trust": "trusted", "sas_emoji": ["🐶"], "sas_names": ["Dog"]
        ]))
        XCTAssertEqual(call.state, .connected)
        XCTAssertEqual(call.peer.rawValue, "alice@example.org", "the resource dropped")
        XCTAssertEqual(call.name, "Alice", "the roster's name, trimmed")
        XCTAssertTrue(call.video)
        XCTAssertTrue(call.isAnswered)
        XCTAssertNotNil(call.connectedAt)
        XCTAssertEqual(call.trust, "trusted")
        XCTAssertEqual(call.sas, [CallSASEmoji(emoji: "🐶", name: "Dog")])
        XCTAssertEqual(fixture.model.activeAccount?.rawValue, me)
        XCTAssertTrue(fixture.model.hasLiveCall)

        let other = try await makeModel()
        let plain = try await recovered(other, callRow("s9", extra: ["encryption": "dtls", "omemo_trust": "trusted"]))
        XCTAssertEqual(plain.trust, "", "a trust word only for an OMEMO-sealed fingerprint")
    }

    func testTheInCallControlsOfAVideoCall() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1", extra: ["video_remote": true]))
        let model = fixture.model

        model.toggleVideo()
        await waitUntil { !fixture.transport.calls("calls", "set_video").isEmpty }
        XCTAssertEqual(sent(fixture, "set_video")["on"].boolValue, false)
        XCTAssertEqual(model.activeCall?.isVideoEnabled, false)
        model.switchCamera()
        model.toggleVideo()
        await waitUntil { fixture.transport.calls("calls", "set_video").count == 2 }
        XCTAssertEqual(sent(fixture, "set_video")["on"].boolValue, true)
        model.switchCamera()

        model.toggleMute()
        XCTAssertEqual(model.activeCall?.isMuted, true)
        let speaker = model.activeCall?.isSpeakerEnabled
        model.toggleSpeaker()
        XCTAssertNotEqual(model.activeCall?.isSpeakerEnabled, speaker, "shown at once; put back if the route would not change")
        await settle()
    }

    func testTheBackendsCallEventsUpdateTheCall() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1"))
        let transport = fixture.transport
        transport.emit("calls", "Encryption", acc: me, ["sid": "s1", "encryption": "dtls", "trust": "none"])
        transport.emit("calls", "VideoTrack", acc: me, ["sid": "s1"])
        transport.emit("calls", "VideoPreview", acc: me, ["sid": "s1"])
        await waitUntil { @MainActor in fixture.model.activeCall?.isLocalVideoAvailable == true }
        XCTAssertEqual(fixture.model.activeCall?.encryption, "dtls")
        XCTAssertEqual(fixture.model.activeCall?.isRemoteVideoAvailable, true)

        transport.emit("calls", "VideoEnded", acc: me, ["sid": "s1"])
        transport.emit("calls", "Ringing", acc: me, ["sid": "s1"])
        transport.emit("calls", "Mystery", acc: me, ["sid": "s1"])
        transport.emit("calls", "Warning", acc: me, ["sid": "other", "reason": "not ours"])
        transport.emit("calls", "Warning", acc: me, ["sid": "s1", "reason": "done"])
        await waitUntil { @MainActor in fixture.model.activeCall?.warning == "done" }
        let call = try XCTUnwrap(fixture.model.activeCall)
        XCTAssertFalse(call.isRemoteVideoAvailable)
        XCTAssertFalse(call.isLocalVideoAvailable)
        XCTAssertEqual(call.state, .connected, "a connected call does not ring again")
    }

    func testACallTheBackendLostEndsAsFailedAndStaysToBeClosed() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1"))
        recover(fixture, [])
        await waitUntil { @MainActor in fixture.model.activeCall?.state == .failed }
        XCTAssertEqual(fixture.model.activeCall?.endReason, "stream lost")
        XCTAssertFalse(fixture.model.hasLiveCall)
        fixture.model.hangUp()
        fixture.model.closeFinished()
        XCTAssertNil(fixture.model.activeCall)
    }

    // MARK: - Each end and its outcome

    func testOurHangUpNamesTheOutcomeByHowFarTheCallGot() async throws {
        let cases: [(JSONValue, CallOutcome)] = [
            (callRow("a", state: "active"), .ended),
            (callRow("b", state: "proposed"), .unanswered),
            (callRow("c", direction: "incoming", state: "proceeded"), .declined)
        ]
        for (row, outcome) in cases {
            let fixture = try await makeModel()
            let call = try await recovered(fixture, row)
            fixture.model.hangUp()
            await waitUntil { @MainActor in fixture.model.activeCall?.isLive != true }
            XCTAssertEqual(sent(fixture, "hangup")["sid"].stringValue, call.id)
            XCTAssertEqual(sent(fixture, "hangup")["reason"], "success")
            XCTAssertEqual(fixture.model.activeCall?.outcome, outcome, call.id)
            await waitUntil(timeout: .seconds(3)) { @MainActor in fixture.model.activeCall == nil }
        }
    }

    func testAnIncomingCallNobodyAnsweredGoesAtOnceAndAnotherDevicesEndAfterAMoment() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1", direction: "in", state: "proposed"))
        fixture.transport.emit("calls", "Ended", acc: me, ["sid": "s1", "outcome": "missed"])
        await waitUntil { @MainActor in fixture.model.activeCall == nil }

        _ = try await recovered(fixture, callRow("s2"))
        fixture.transport.emit("calls", "Ended", acc: me, ["sid": "s2", "outcome": "other_device"])
        await waitUntil { @MainActor in fixture.model.activeCall?.outcome == .otherDevice }
        await waitUntil(timeout: .seconds(3)) { @MainActor in fixture.model.activeCall == nil }
    }

    func testStoppingTheModelEndsTheLiveCall() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1"))
        await fixture.model.stop()
        XCTAssertEqual(sent(fixture, "hangup")["sid"], "s1")
        XCTAssertNil(fixture.model.activeCall)
    }

    // MARK: - Incoming calls refused before CallKit

    func testARingingCallFromAStrangerIsDeclinedWhenStrangersMayNotCall() async throws {
        let fixture = try await makeModel()
        fixture.model.setCallsFromUnknownEnabled(false)
        recover(fixture, [callRow("s1", peer: "eve@example.org", direction: "incoming", state: "ringing")])
        await waitUntil { !fixture.transport.calls("calls", "reject").isEmpty }
        XCTAssertEqual(sent(fixture, "reject")["sid"], "s1")
        XCTAssertEqual(sent(fixture, "reject")["reason"], "decline")
        XCTAssertNil(fixture.model.activeCall)
    }

    func testAnIncomingCallInTheBackgroundWithoutAPushIsBusy() async throws {
        let fixture = try await makeModel()
        fixture.model.setCallsFromUnknownEnabled(false)
        fixture.model.setForeground(false)
        fixture.transport.emit("calls", "Incoming", acc: me, ["sid": "s1", "from": "", "video": false])
        fixture.transport.emit("calls", "Incoming", acc: me, ["sid": "s2", "from": "alice@example.org/phone", "video": true])
        await waitUntil { !fixture.transport.calls("calls", "reject").isEmpty }
        XCTAssertEqual(sent(fixture, "reject")["sid"], "s2", "a contact gets past the stranger rule; no caller, no call")
        XCTAssertEqual(sent(fixture, "reject")["reason"], "busy")
        fixture.transport.emit("calls", "Incoming", acc: me, ["sid": "s3", "from": .string(me)])
        await waitUntil { fixture.transport.calls("calls", "reject").count == 2 }
        XCTAssertEqual(sent(fixture, "reject")["sid"], "s3", "our own other device is no stranger")
    }

    func testASecondCallWhileOneIsLiveIsBusyAndSoIsPlacingOne() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1"))
        fixture.transport.emit("calls", "Incoming", acc: me, ["sid": "s1", "from": "alice@example.org"])
        fixture.transport.emit("calls", "Incoming", acc: me, ["sid": "s2", "from": "bob@example.org"])
        await waitUntil { !fixture.transport.calls("calls", "reject").isEmpty }
        XCTAssertEqual(sent(fixture, "reject")["sid"], "s2", "the call we have is not a second one")
        XCTAssertEqual(sent(fixture, "reject")["reason"], "busy")

        recover(fixture, [callRow("s1"), callRow("s3", peer: "carol@example.org")])
        await settle()
        XCTAssertEqual(fixture.model.activeCall?.id, "s1", "a second live row is not taken up")

        await fixture.model.startCall(to: try BareJID("bob@example.org"), account: try BareJID(me), video: false)
        XCTAssertNotNil(fixture.model.notice)
        fixture.model.dismissNotice()
        await fixture.model.startCall(to: try BareJID(me), account: try BareJID(me), video: false)
        XCTAssertNil(fixture.model.notice, "ourselves: nothing")
        XCTAssertTrue(fixture.transport.calls("calls", "start").isEmpty)

        fixture.transport.emit("groupcall", "Joined", acc: me, ["jid": "club-call@conference.example.org"])
        await settle()
        XCTAssertFalse(fixture.model.isInGroupCall, "a group call does not take the session from a 1:1 call")
    }

    func testAPushForACallAlreadyHereOrWhileBusyIsNotReported() async throws {
        let fixture = try await makeModel()
        let nobody = AppCallPush(sender: "", sessionID: "p0", media: [.audio])
        let unreadable = await fixture.model.reportIncomingVoIPPush(nobody)
        XCTAssertFalse(unreadable)
        _ = try await recovered(fixture, callRow("s1"))
        let same = await fixture.model.reportIncomingVoIPPush(AppCallPush(sender: "alice@example.org", sessionID: "s1", media: [.audio]))
        XCTAssertFalse(same)
        let busy = await fixture.model.reportIncomingVoIPPush(AppCallPush(sender: "bob@example.org", sessionID: "p2", media: [.video]))
        XCTAssertFalse(busy)
    }

    // MARK: - The peer connection

    func testAPeerForTheCallMarksItConnectingAndAGroupPeerIsRefusedToTheBackend() async throws {
        let fixture = try await makeModel()
        _ = try await recovered(fixture, callRow("s1", state: "proposed"))
        fixture.transport.emit("media", "HostCommand", ["op": "createPeer", "pc": "pc1", "iceServers": ["stun:stun.example.org"]])
        await waitUntil { @MainActor in fixture.model.activeCall?.state == .connecting }
        XCTAssertEqual(fixture.model.activeCall?.isAnswered, true)
        // The camera the simulator lacks: the self-view goes, and the call hears of it.
        fixture.transport.emit("media", "HostCommand", ["op": "addTrack", "pc": "pc1", "track": "v0", "kind": "video"])
        fixture.transport.emit("media", "HostCommand", ["op": "attachVideoSender", "pc": "pc1", "track": "v0"])
        await waitUntil { fixture.transport.calls("media", "host_event").contains { $0.args["op"] == "attachVideoSender" } }
        fixture.transport.emit("media", "HostCommand", ["op": "closePeer", "pc": "pc1"])
        await waitUntil { @MainActor in fixture.model.activeCall?.isLocalVideoAvailable == false }

        fixture.transport.emit("media", "HostCommand", ["op": "createPeer", "pc": "pc2", "room": "club@conference.example.org"])
        await waitUntil { fixture.transport.calls("media", "host_event").contains { $0.args["pc"] == "pc2" } }
        let event = try XCTUnwrap(fixture.transport.calls("media", "host_event").last { $0.args["pc"] == "pc2" }).args
        XCTAssertEqual(event["pc"], "pc2")
        XCTAssertEqual(event["type"], "error")
        XCTAssertEqual(event["fatal"].boolValue, true)
    }

    // MARK: - CallKit

    func testCallKitsActionsDriveTheCall() async throws {
        let fixture = try await makeModel()
        let call = try await recovered(fixture, callRow("s1"))
        let callKit = fixture.callKit

        let stranger = CXStartCallAction(call: UUID(), handle: CXHandle(type: .generic, value: "x"))
        callKit.provider(provider, perform: stranger)
        let start = CXStartCallAction(call: call.callKitID, handle: CXHandle(type: .generic, value: "Alice"))
        callKit.provider(provider, perform: start)
        await waitUntil { @MainActor in fixture.model.activeCall?.isKnownToCallKit == true }
        await settle()

        let mute = CXSetMutedCallAction(call: call.callKitID, muted: true)
        callKit.provider(provider, perform: mute)
        await waitUntil { @MainActor in fixture.model.activeCall?.isMuted == true }
        let strangerMute = CXSetMutedCallAction(call: UUID(), muted: true)
        callKit.provider(provider, perform: strangerMute)
        await settle()

        callKit.provider(provider, didActivate: AVAudioSession.sharedInstance())
        callKit.provider(provider, didDeactivate: AVAudioSession.sharedInstance())
        callKit.provider(provider, timedOutPerforming: CXAnswerCallAction(call: call.callKitID))
        callKit.provider(provider, timedOutPerforming: CXPlayDTMFCallAction(call: call.callKitID, digits: "1", type: .singleTone))
        let held = CXSetHeldCallAction(call: call.callKitID, onHold: true)
        let dtmf = CXPlayDTMFCallAction(call: call.callKitID, digits: "1", type: .singleTone)
        let group = CXSetGroupCallAction(call: call.callKitID, callUUIDToGroupWith: nil)
        callKit.provider(provider, perform: held)
        callKit.provider(provider, perform: dtmf)
        callKit.provider(provider, perform: group)

        let answer = CXAnswerCallAction(call: call.callKitID)
        callKit.provider(provider, perform: answer)
        let strangerAnswer = CXAnswerCallAction(call: UUID())
        callKit.provider(provider, perform: strangerAnswer)
        await settle()
        XCTAssertEqual(fixture.model.activeCall?.state, .connected, "only a ringing call is answered")

        let strangerEnd = CXEndCallAction(call: UUID())
        callKit.provider(provider, perform: strangerEnd)
        let end = CXEndCallAction(call: call.callKitID)
        callKit.provider(provider, perform: end)
        await waitUntil { @MainActor in fixture.model.activeCall?.isLive == false }
        XCTAssertEqual(sent(fixture, "hangup")["sid"], "s1")
        XCTAssertEqual(fixture.model.activeCall?.endedByCallKit, true)
        callKit.provider(provider, perform: CXEndCallAction(call: call.callKitID))
        await settle()
        XCTAssertEqual(fixture.transport.calls("calls", "hangup").count, 1, "a call already over is not hung up again")
        await settle()
    }

    func testATransactionCallKitRefusesFallsBackToTheAppsOwnPath() async throws {
        let fixture = try await makeModel()
        let call = try await recovered(fixture, callRow("s1"))
        // CallKit takes the start; the system never heard of the call, so
        // what is asked of it next fails.
        fixture.callKit.provider(provider, perform: CXStartCallAction(call: call.callKitID, handle: CXHandle(type: .generic, value: "Alice")))
        await waitUntil { @MainActor in fixture.model.activeCall?.isKnownToCallKit == true }

        fixture.model.toggleMute()
        fixture.callKit.requestAnswer(call)
        fixture.model.hangUp()
        await waitUntil { !fixture.transport.calls("calls", "hangup").isEmpty }
        XCTAssertEqual(sent(fixture, "hangup")["sid"], "s1", "the end goes through without CallKit")
    }

    func testAnOutgoingCallCallKitHasIsReportedConnectedAndEndedWithIt() async throws {
        let fixture = try await makeModel()
        let call = try await recovered(fixture, callRow("s1", state: "proposed"))
        fixture.callKit.provider(provider, perform: CXStartCallAction(call: call.callKitID, handle: CXHandle(type: .generic, value: "Alice")))
        await waitUntil { @MainActor in fixture.model.activeCall?.isKnownToCallKit == true }
        fixture.transport.emit("calls", "Active", acc: me, ["sid": "s1"])
        await waitUntil { @MainActor in fixture.model.activeCall?.state == .connected }
        await fixture.model.terminateActiveCall()
        XCTAssertEqual(sent(fixture, "hangup")["sid"], "s1")
        XCTAssertNil(fixture.model.activeCall)
    }

    func testAGroupCallHoldsTheSessionWithItsOwnMuteAndSpeaker() async throws {
        let fixture = try await makeModel()
        let model = fixture.model
        model.toggleGroupCallMute()
        model.toggleGroupCallSpeaker()
        XCTAssertFalse(model.isGroupCallMuted, "no group call, nothing to mute")
        let room = "club-call@conference.example.org"
        fixture.transport.emit("groupcall", "Joined", acc: me, ["jid": .string(room)])
        await waitUntil { @MainActor in model.isInGroupCall }
        XCTAssertTrue(model.hasLiveCall)
        model.beginGroupCall()
        model.toggleGroupCallMute()
        model.toggleGroupCallSpeaker()
        XCTAssertTrue(model.isGroupCallMuted)
        XCTAssertFalse(model.isGroupCallSpeakerOn)
        fixture.transport.emit("groupcall", "Left", acc: me, ["jid": "another@conference.example.org"])
        fixture.transport.emit("groupcall", "Left", acc: me, ["jid": .string(room)])
        await waitUntil { @MainActor in !model.isInGroupCall }
        model.endGroupCall()
    }

    func testACallKitResetEndsTheCallAndForgetsIt() async throws {
        let fixture = try await makeModel()
        fixture.callKit.providerDidReset(provider)
        _ = try await recovered(fixture, callRow("s1"))
        fixture.callKit.providerDidReset(provider)
        await waitUntil { @MainActor in fixture.model.activeCall == nil }
        XCTAssertEqual(sent(fixture, "hangup")["reason"], "general-error")
    }

    func testTheActionStoreKeepsEachActionUntilItIsTaken() {
        var store = CallKitActionStore()
        let action = CXEndCallAction(call: UUID())
        store.store(action)
        XCTAssertEqual(store.count, 1)
        XCTAssertTrue(store.take(action.uuid) === action)
        XCTAssertNil(store.take(action.uuid))
        store.store(action)
        store.removeAll()
        XCTAssertEqual(store.count, 0)
    }
}
