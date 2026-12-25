import CallKit
import Foundation
import XCTest
@testable import AnotherIM

/// A ring that ends wherever it is ended: the backend's `calls Ended` told
/// to CallKit with the reason it means, a pushed ring nothing confirms given
/// up, a sid that was over never rung again by a push for it, mod_apush's
/// call-end push stopping a ring the backend has not heard of, the ring's
/// length libtacky's `offer_timeout`; and the call tier's stranger rule,
/// which reads the roster's mirror, and the one call's slot taken before a
/// second tap can.
@MainActor
final class CallRingTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let stranger = try! BareJID("eve@example.net") // swiftlint:disable:this force_try

    // MARK: - calls Ended → CXCallEndedReason

    func testAnEndElsewhereIsToldAsSuch() {
        // A sibling's <reject/> or <proceed/> carbon, or its <accept/>
        // (calls.tcl HandleJmiReject/HandleJmiProceed/HandleJmiAccept): one
        // outcome, other_device, which does not say which of the two.
        XCTAssertEqual(CallsModel.callKitReason(.otherDevice, direction: .incoming), .answeredElsewhere)
        // The caller's <retract/>, or the backend's ring running out.
        XCTAssertEqual(CallsModel.callKitReason(.missed, direction: .incoming), .unanswered)
        XCTAssertEqual(CallsModel.callKitReason(.unanswered, direction: .outgoing), .unanswered)
        XCTAssertEqual(CallsModel.callKitReason(.ended, direction: .incoming), .remoteEnded)
        XCTAssertEqual(CallsModel.callKitReason(.declined, direction: .outgoing), .remoteEnded)
        XCTAssertEqual(CallsModel.callKitReason(.failed, direction: .incoming), .failed)
        XCTAssertEqual(CallsModel.callKitReason(.unknown, direction: .incoming), .failed)
    }

    func testTheEndedEventNamesItsCallBySidAndItsOutcome() {
        let args: TackyArgs = ["acc": "me@example.org", "sid": "tk-1", "outcome": "other_device", "direction": "in", "duration_ms": 0, "video": false]
        let event = XMPPEvent(TackyEvent(module: "calls", name: "Ended", args: .object(args)))
        guard case .call(let name, let sid, let fields) = event.kind else {
            return XCTFail("not a call event: \(event.kind)")
        }
        XCTAssertEqual(name, "Ended")
        XCTAssertEqual(sid, "tk-1")
        XCTAssertEqual(CallOutcome(wire: fields["outcome"].stringValue), .otherDevice)
        XCTAssertTrue(CallsModel.wants(event))
        XCTAssertEqual(CallOutcome(wire: "missed"), .missed)
        XCTAssertEqual(CallOutcome(wire: "something new"), .unknown)
    }

    // MARK: - CallRingWatch

    func testAPushNothingConfirmsIsOverInHalfAMinute() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: false)
        XCTAssertEqual(watch.nextDeadline, start + .seconds(30))
        XCTAssertTrue(watch.expire(at: start + .seconds(29)).isEmpty)

        let due = watch.expire(at: start + .seconds(30))
        XCTAssertEqual(due.map(\.sid), ["tk-1"])
        XCTAssertEqual(due.map(\.expiry), [.unconfirmed])
        XCTAssertNil(watch.nextDeadline)
        XCTAssertTrue(watch.isOver("tk-1", at: start + .seconds(31)))
    }

    func testAConfirmedRingRunsToTheCallersRingAndAMargin() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: false)
        watch.confirm("tk-1")
        XCTAssertTrue(watch.expire(at: start + .seconds(45)).isEmpty)
        XCTAssertEqual(watch.nextDeadline, start + .seconds(70))
        XCTAssertEqual(watch.expire(at: start + .seconds(70)).map(\.expiry), [.rangOut])
    }

    func testARingReportedAgainKeepsWhenItStarted() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: false)
        watch.ring("tk-1", at: start + .seconds(20), confirmed: true)
        XCTAssertEqual(watch.deadline(of: "tk-1"), start + .seconds(70))
    }

    func testAnAnsweredRingIsNoLongerWatchedNorOver() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: true)
        watch.answered("tk-1")
        XCTAssertNil(watch.nextDeadline)
        XCTAssertTrue(watch.expire(at: start + .seconds(600)).isEmpty)
        XCTAssertFalse(watch.isOver("tk-1", at: start + .seconds(1)))
    }

    func testTheSameProposePushedAgainIsStaleForTenMinutes() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: true)
        watch.ended("tk-1", at: start + .seconds(5))
        XCTAssertNil(watch.deadline(of: "tk-1"))
        XCTAssertTrue(watch.isOver("tk-1", at: start + .seconds(5 + 599)))
        XCTAssertFalse(watch.isOver("tk-1", at: start + .seconds(5 + 600)))
        XCTAssertFalse(watch.isOver("tk-2", at: start + .seconds(6)))
    }

    func testTheRingDueFirstIsTheNextDeadline() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: true)
        watch.ring("tk-2", at: start + .seconds(10), confirmed: false)
        XCTAssertEqual(watch.nextDeadline, start + .seconds(40))
        XCTAssertEqual(watch.expire(at: start + .seconds(40)).map(\.sid), ["tk-2"])
        XCTAssertEqual(watch.nextDeadline, start + .seconds(70))
    }

    func testTheRingFollowsLibtackysOfferTimeout() {
        // setting.tcl tacky_offer_timeout_ms: whole seconds, 10 to 600,
        // anything else the default 60.
        XCTAssertEqual(CallRingWatch.ringCap(setting: "90"), .seconds(90))
        XCTAssertEqual(CallRingWatch.ringCap(setting: "10"), .seconds(10))
        XCTAssertEqual(CallRingWatch.ringCap(setting: "600"), .seconds(600))
        for unusable in [nil, "", "9", "601", "1.5", "soon"] {
            XCTAssertEqual(CallRingWatch.ringCap(setting: unusable), .seconds(60), String(describing: unusable))
        }

        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ringCap = .seconds(90)
        watch.ring("tk-1", at: start, confirmed: true)
        XCTAssertEqual(watch.deadline(of: "tk-1"), start + .seconds(100))
        XCTAssertTrue(watch.expire(at: start + .seconds(99)).isEmpty)
        XCTAssertEqual(watch.expire(at: start + .seconds(100)).map(\.expiry), [.rangOut])

        // A ring shorter than the wait for the backend's propose bounds both.
        watch.ringCap = .seconds(10)
        watch.ring("tk-2", at: start, confirmed: false)
        XCTAssertEqual(watch.deadline(of: "tk-2"), start + .seconds(20))
    }

    func testACallEndedElsewhereIsOverAndRemembered() {
        let start = ContinuousClock.now
        var watch = CallRingWatch()
        watch.ring("tk-1", at: start, confirmed: false)
        watch.endedElsewhere("tk-1", at: start + .seconds(2))
        XCTAssertNil(watch.nextDeadline)
        XCTAssertTrue(watch.isOver("tk-1", at: start + .seconds(3)))
        XCTAssertTrue(watch.isEndedElsewhere("tk-1", at: start + .seconds(3)))
        XCTAssertFalse(watch.isEndedElsewhere("tk-1", at: start + .seconds(2 + 600)))
        // A ring that ran out here was not ended elsewhere.
        watch.ring("tk-2", at: start, confirmed: true)
        watch.ended("tk-2", at: start + .seconds(70))
        XCTAssertFalse(watch.isEndedElsewhere("tk-2", at: start + .seconds(71)))
    }

    // MARK: - The call-end push

    func testACallEndPushForACallNotRingingAsksForAPlaceholderAndKeepsTheLateProposeSilent() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        let end = AppCallEndPush(account: account.rawValue, caller: contact.rawValue, sessionID: "tk-1", reason: .elsewhere)
        let held = await model.endRingFromPush(end)
        XCTAssertFalse(held, "no call in CallKit: PushKit needs one reported and ended")
        XCTAssertFalse(model.hasLiveCall)

        // The backend, on libtacky without the archive read, hears the
        // propose after the call was taken elsewhere: nothing rings, nothing
        // is declined on the user's behalf.
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(contact.rawValue), "video": false])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(model.call)
        XCTAssertFalse(transport.sentMethods.contains("calls reject"), "\(transport.sentMethods)")

        // The same push for it again is stale: it never rings.
        let push = AppCallPush(sender: contact.rawValue, sessionID: "tk-1", media: [.audio], name: "Ann", account: account.rawValue)
        let reported = await model.reportIncomingVoIPPush(push)
        XCTAssertFalse(reported)
    }

    func testACallEndPushThatEndsTheOnlyRingAsksForAPlaceholder() async throws {
        let (model, _) = try await makeModel(mirror: [contact.rawValue])
        let push = AppCallPush(sender: contact.rawValue, sessionID: "tk-1", media: [.audio], name: "Ann", account: account.rawValue)
        // Rung by its push, where CallKit takes the report (a test host may refuse it).
        if await model.reportIncomingVoIPPush(push) {
            XCTAssertTrue(model.hasCallKitCall)
        }
        let end = AppCallEndPush(account: account.rawValue, caller: contact.rawValue, sessionID: "tk-1", reason: .elsewhere)
        let held = await model.endRingFromPush(end)
        // Read after the ring was ended: the call it ended counts for nothing.
        XCTAssertFalse(held, "the only call is gone: PushKit needs one reported and ended")
        XCTAssertFalse(model.hasCallKitCall)
    }

    func testAPlaceholderForACallEndPushIsNamedAfterTheCaller() {
        var callers = CallerMirror()
        callers.set(account: account.rawValue, rows: [roster(contact.rawValue, name: "Ann")])
        let retract = { (caller: String) in
            AppCallEndPush(account: self.account.rawValue, caller: caller, sessionID: "tk-1", reason: .retracted)
        }
        XCTAssertEqual(CallsModel.callEndName(retract(contact.rawValue), callers: callers), "Ann", "the roster's name")
        XCTAssertEqual(CallsModel.callEndName(retract(stranger.rawValue), callers: callers), stranger.rawValue, "else the JID")
        XCTAssertEqual(CallsModel.callEndName(retract(""), callers: callers), "another.im", "a push that names no one")
    }

    func testACallEndPushLeavesOtherCallsRinging() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        _ = await model.endRingFromPush(AppCallEndPush(account: account.rawValue, caller: contact.rawValue, sessionID: "tk-1", reason: .retracted))
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-2", "from": .string(contact.rawValue), "video": false])
        // Rung (CallKit took it) or, where CallKit refuses a report, turned
        // away as busy: either way handled, not skipped as over.
        await waitUntil(timeout: .seconds(15)) {
            await MainActor.run { model.call?.id == "tk-2" } || transport.sentMethods.contains("calls reject")
        }
        XCTAssertTrue(model.call?.id == "tk-2" || transport.sentMethods.contains("calls reject"))
    }

    func testTheRingCapIsReadFromTheBackend() async throws {
        UserDefaults.standard.removeObject(forKey: CallsModel.ringCapKey)
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: CallsModel.ringCapKey) }
        let (model, _) = try await makeModel(mirror: [contact.rawValue], offerTimeout: "120")
        XCTAssertEqual(model.ringCap, .seconds(60))
        await model.readRingCap()
        XCTAssertEqual(model.ringCap, .seconds(120))
        // Kept for a ring a push starts before the backend can be asked.
        XCTAssertEqual(UserDefaults.standard.string(forKey: CallsModel.ringCapKey), "120")
        let (next, _) = try await makeModel(mirror: [contact.rawValue])
        XCTAssertEqual(next.ringCap, .seconds(120))
    }

    // MARK: - The callers' mirror

    func testTheMirrorKnowsTheRosterItSaw() {
        var mirror = CallerMirror()
        XCTAssertNil(mirror.isKnown(contact.rawValue, account: account.rawValue))
        mirror.set(account: "Me@Example.org", rows: [roster("Ann@Example.org", name: " Ann ")])
        XCTAssertEqual(mirror.isKnown(contact.rawValue, account: account.rawValue), true)
        XCTAssertEqual(mirror.isKnown(stranger.rawValue, account: account.rawValue), false)
        XCTAssertEqual(mirror.isKnown(contact.rawValue, account: ""), true)
        XCTAssertNil(mirror.isKnown(contact.rawValue, account: "other@example.org"))
        XCTAssertEqual(mirror.name(contact.rawValue, account: account.rawValue), "Ann")
        mirror.remove(account: account.rawValue)
        XCTAssertNil(mirror.isKnown(contact.rawValue, account: ""))
    }

    func testTheMirrorSurvivesItsFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var mirror = CallerMirror()
        mirror.set(account: account.rawValue, rows: [roster(contact.rawValue, name: "Ann")])
        try mirror.save(to: url)
        XCTAssertEqual(CallerMirror.load(from: url), mirror)
        XCTAssertEqual(CallerMirror.load(from: nil), CallerMirror())
    }

    // MARK: - The stranger rule in the call tier

    func testAContactRingsWhenTheRosterIsNotServed() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        model.setCallsFromStrangers([account.rawValue: false])
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(contact.rawValue), "video": false])
        await waitUntil(timeout: .seconds(15)) { await MainActor.run { model.call?.id == "tk-1" } || transport.sentMethods.contains("calls reject") }
        XCTAssertFalse(Self.declines(transport), "a contact was declined: \(transport.sentMethods)")
    }

    func testAStrangerIsDeclinedWhenTheRosterIsNotServed() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        model.setCallsFromStrangers([account.rawValue: false])
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(stranger.rawValue), "video": false])
        await waitUntil(timeout: .seconds(15)) { Self.declines(transport) }
        XCTAssertNil(model.call)
    }

    func testAPushIsAStrangersOnlyWhenNeitherTheServerNorTheMirrorNamesTheCaller() async throws {
        let (model, _) = try await makeModel(mirror: [contact.rawValue])
        let fromStranger = AppCallPush(sender: stranger.rawValue, sessionID: "tk-1", media: [.audio], name: nil, account: account.rawValue)
        let fromContact = AppCallPush(sender: contact.rawValue, sessionID: "tk-2", media: [.audio], name: nil, account: account.rawValue)
        let named = AppCallPush(sender: stranger.rawValue, sessionID: "tk-3", media: [.audio], name: "Eve", account: account.rawValue)
        XCTAssertTrue(model.isStrangerPush(fromStranger, peer: stranger), "an account not read yet is private")
        model.setCallsFromStrangers([account.rawValue: true, "other@example.org": false])
        XCTAssertFalse(model.isStrangerPush(fromStranger, peer: stranger), "the rule is off")
        let unnamed = AppCallPush(sender: stranger.rawValue, sessionID: "tk-4", media: [.audio], name: nil, account: "")
        XCTAssertTrue(model.isStrangerPush(unnamed, peer: stranger), "no account named: one refusing refuses")
        model.setCallsFromStrangers([account.rawValue: false])
        XCTAssertTrue(model.isStrangerPush(fromStranger, peer: stranger))
        XCTAssertFalse(model.isStrangerPush(fromContact, peer: contact))
        XCTAssertFalse(model.isStrangerPush(named, peer: stranger), "the server's roster names the caller")
    }

    func testTheStrangerRuleIsTheCalledAccounts() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        model.setCallsFromStrangers([account.rawValue: true, "other@example.org": false])
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(stranger.rawValue), "video": false])
        await waitUntil(timeout: .seconds(15)) { await MainActor.run { model.call?.id == "tk-1" } || transport.sentMethods.contains("calls reject") }
        XCTAssertFalse(Self.declines(transport), "the called account lets strangers ring: \(transport.sentMethods)")
    }

    // MARK: - One call placed at a time

    func testADoubleTapPlacesOneCall() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        let peer = contact
        let owner = account
        let first = Task { await model.startCall(to: peer, account: owner) }
        let second = Task { await model.startCall(to: peer, account: owner) }
        let refusals = await [first.value, second.value].compactMap(\.self)
        XCTAssertEqual(transport.sentMethods.filter { $0 == "calls start" }.count, 1)
        XCTAssertEqual(refusals.count, 1, "the second tap is told a call is on")
        XCTAssertEqual(model.call?.id, "tk-out")
    }

    /// the account called is on this device too and is answered on another: its end is not our call's
    func testAnotherAccountsEndOfTheSameCallLeavesOursOn() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        await model.startCall(to: contact, account: account)
        XCTAssertEqual(model.call?.id, "tk-out")
        transport.emit("calls", "Ended", ["acc": .string(contact.rawValue), "sid": "tk-out", "outcome": "other_device", "reason": ""])
        // events come in order: once ours is heard, the other account's was
        transport.emit("calls", "Ringing", ["acc": .string(account.rawValue), "sid": "tk-out"])
        await waitUntil { await MainActor.run { model.call?.phase == .ringingOut } }
        XCTAssertEqual(model.call?.phase, .ringingOut)
        XCTAssertNil(model.call?.outcome)
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "ended", "reason": ""])
        await waitUntil { await MainActor.run { model.call?.outcome == .ended } }
        XCTAssertEqual(model.call?.outcome, .ended)
    }

    func testARefusedPermissionFreesTheSlot() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        model.microphonePermission = { false }
        await model.startCall(to: contact, account: account)
        XCTAssertFalse(model.hasLiveCall)
        model.microphonePermission = { true }
        await model.startCall(to: contact, account: account)
        XCTAssertEqual(transport.sentMethods.filter { $0 == "calls start" }.count, 1)
    }

    // MARK: - Helpers

    /// A started model over a fake backend in storage `call`: `roster get`
    /// refused, as libtacky refuses it there, and the mirror holding
    /// `mirror` for the account.
    func testACallRingsInTheBackgroundWithoutAPush() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        model.setForeground(false)
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(contact.rawValue), "video": false])
        await waitUntil(timeout: .seconds(15)) { await MainActor.run { model.call?.id == "tk-1" } || transport.sentMethods.contains("calls reject") }
        XCTAssertEqual(model.call?.id, "tk-1", "turned away: \(transport.sentMethods)")
    }

    private func makeModel(mirror: [String], startSid: String = "tk-out", offerTimeout: String = "", callKit: FakeCallKit = FakeCallKit()) async throws -> (CallsModel, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var callers = CallerMirror()
        callers.set(account: account.rawValue, rows: mirror.map { roster($0, name: "") })
        try callers.save(to: url)

        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("roster", "get"):
                transport.fail(token, "roster get: the main tier is closed (storage `call`)")

            case ("calls", "start"):
                transport.answer(token, .string(startSid))

            case ("setting", "get"):
                transport.answer(token, .string(frame.args["key"].stringValue == "offer_timeout" ? offerTimeout : ""))

            default:
                transport.answer(token, "")
            }
        }
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit, callersURL: url)
        model.microphonePermission = { true }
        await model.start()
        addTeardownBlock { await model.stop() }
        return (model, transport)
    }

    private nonisolated static func declines(_ transport: FakeTransport) -> Bool {
        transport.sent.contains { $0.module == "calls" && $0.method == "reject" && $0.args["reason"].stringValue == "decline" }
    }

    private func roster(_ jid: String, name: String) -> RosterItem {
        RosterItem(.object(["jid": .string(jid), "name": .string(name), "subscription": "both", "ask": "", "approved": false, "groups": []]))
    }
}

extension CallRingTests {
    /// anotherim-js `tellMuted`: the peer hears of our mute once the call has its session, one made while it rang at `Active`
    func testThePeerIsToldOfOurMute() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        await model.startCall(to: contact, account: account)
        model.toggleMute()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(transport.sentMethods.contains("calls set_mute"), "a call still ringing has no session to tell")
        transport.emit("calls", "Active", ["acc": .string(account.rawValue), "sid": "tk-out"])
        await waitUntil { transport.sentMethods.contains("calls set_mute") }
        let told = try XCTUnwrap(transport.last("calls", "set_mute"))
        XCTAssertEqual(told.args["on"], 1)
        XCTAssertEqual(told.args["media"], "audio")
        XCTAssertEqual(told.args["sid"], "tk-out")
        model.toggleMute()
        await waitUntil { transport.last("calls", "set_mute")?.args["on"] == 0 }
        XCTAssertEqual(transport.last("calls", "set_mute")?.args["on"], 0)
    }
}

// MARK: - A push's ring before the backend hears the call

extension CallRingTests {
    private func push(_ sid: String) -> AppCallPush {
        AppCallPush(sender: contact.rawValue, sessionID: sid, media: [.audio], name: "Ann", account: account.rawValue)
    }

    private func incoming(_ transport: FakeTransport, _ sid: String) {
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": .string(sid), "from": .string(contact.rawValue), "video": false])
    }

    func testAPushAnsweredBeforeTheProposeIsAcceptedWhenItComes() async throws {
        let callKit = FakeCallKit()
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        let rang = await model.reportIncomingVoIPPush(push("tk-a"))
        let callID = try XCTUnwrap(callKit.ringing.first)
        XCTAssertTrue(rang)
        callKit.deliver(.action(.answer, callID, UUID()))
        await settle()
        incoming(transport, "tk-a")
        await waitUntil(timeout: .seconds(15)) { transport.sentMethods.contains("calls accept") }
        XCTAssertFalse(transport.sentMethods.contains("calls reject"), "\(transport.sentMethods)")
    }

    func testAPushEndedBeforeTheProposeIsDeclinedWhenItComes() async throws {
        let callKit = FakeCallKit()
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        let rang = await model.reportIncomingVoIPPush(push("tk-e"))
        let callID = try XCTUnwrap(callKit.ringing.first)
        XCTAssertTrue(rang)
        callKit.deliver(.action(.end, callID, UUID()))
        await waitUntil { await MainActor.run { !model.hasCallKitCall } }
        incoming(transport, "tk-e")
        await waitUntil(timeout: .seconds(15)) { transport.sentMethods.contains("calls reject") }
        XCTAssertNil(model.call)
        XCTAssertFalse(transport.sentMethods.contains("calls accept"))
    }

    /// the backend's propose heard while CallKit is told of the push: the push is not parked again, and the answer goes to the call
    func testAProposeHeardWhileThePushIsReportedIsNotParkedAgain() async throws {
        let callKit = FakeCallKit()
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        let propose: TackyArgs = ["acc": .string(account.rawValue), "sid": "tk-i", "from": .string(contact.rawValue), "video": false]
        callKit.whileReporting = {
            transport.emit("calls", "Incoming", propose)
            await waitUntil { await MainActor.run { model.call?.id == "tk-i" } }
        }
        let rang = await model.reportIncomingVoIPPush(push("tk-i"))
        callKit.whileReporting = nil
        XCTAssertTrue(rang)
        let callID = try XCTUnwrap(model.call?.callKitID)
        XCTAssertEqual(model.call?.id, "tk-i")
        callKit.deliver(.action(.answer, callID, UUID()))
        await waitUntil { transport.sentMethods.contains("calls accept") }
    }

    func testAResetDropsAPushThatRang() async throws {
        let callKit = FakeCallKit()
        let (model, _) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        let rang = await model.reportIncomingVoIPPush(push("tk-r"))
        XCTAssertTrue(rang)
        XCTAssertTrue(model.hasLiveCall)
        callKit.deliver(.reset)
        await waitUntil { await MainActor.run { !model.hasLiveCall } }
    }

    /// libtacky 1.5 refuses a stranger's call with the messages closed and says so as `message <Blocked>` alone
    func testAStrangerTheBackendRefusedStopsThePushsRing() async throws {
        let callKit = FakeCallKit()
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        let rang = await model.reportIncomingVoIPPush(push("tk-b"))
        XCTAssertTrue(rang)
        XCTAssertTrue(model.hasCallKitCall)
        transport.emit("message", "Blocked", ["acc": .string(account.rawValue), "from": .string(stranger.rawValue), "reason": "stranger"])
        transport.emit("message", "Blocked", ["acc": .string(account.rawValue), "from": .string(contact.rawValue), "reason": "blocked"])
        await settle()
        XCTAssertTrue(model.hasCallKitCall, "someone else's, and a blocked sender's message, end no ring")
        transport.emit("message", "Blocked", ["acc": .string(account.rawValue), "from": .string(contact.rawValue), "reason": "stranger"])
        await waitUntil { await MainActor.run { !model.hasCallKitCall } }
        XCTAssertFalse(model.hasLiveCall)
    }

    func testAStrangerRefusedOnOneAccountStopsNoRingOfAnother() async throws {
        let callKit = FakeCallKit()
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        let rang = await model.reportIncomingVoIPPush(push("tk-o"))
        XCTAssertTrue(rang)
        let blocked: TackyArgs = ["acc": "other@example.org", "from": .string(contact.rawValue), "reason": "stranger"]
        transport.emit("message", "Blocked", blocked)
        await settle()
        XCTAssertTrue(model.hasCallKitCall)

        // a push of a server that does not name the account may be for any
        model.pendingVoIPPushes["tk-o"]?.account = ""
        transport.emit("message", "Blocked", blocked)
        await waitUntil { await MainActor.run { !model.hasCallKitCall } }
    }

    /// libtacky 1.5 starts the session itself with a device that answers no propose: its connection is made, then it rings
    func testACallStartedWithTheDeviceDirectlyRingsOnceItSaysSo() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        await model.startCall(to: contact, account: account)
        transport.emit("media", "HostCommand", ["op": "createPeer", "pc": "pc1"])
        await waitUntil { await MainActor.run { model.call?.phase == .connecting } }
        transport.emit("calls", "Ringing", ["acc": .string(account.rawValue), "sid": "tk-out"])
        await waitUntil { await MainActor.run { model.call?.phase == .ringingOut } }
    }

    func testStoppingDropsAPushThatRang() async throws {
        let (model, _) = try await makeModel(mirror: [contact.rawValue])
        let rang = await model.reportIncomingVoIPPush(push("tk-s"))
        XCTAssertTrue(rang)
        XCTAssertTrue(model.hasLiveCall)
        await model.stop()
        XCTAssertFalse(model.hasLiveCall)
        XCTAssertFalse(model.hasCallKitCall)
    }
}

extension CallRingTests {
    /// callers.json stays readable for a lock-screen call but goes into no device backup
    func testTheCallerCopyIsKeptOutOfBackups() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("callers.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var mirror = CallerMirror()
        mirror.set(account: account.rawValue, rows: [roster(contact.rawValue, name: "Ann")])
        try mirror.save(to: url)
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(CallerMirror.load(from: url), mirror)
    }
}

extension CallRingTests {
    /// a ring the backend reported ends in CallKit before the push's handling goes on, not after the legs close and the store locks
    func testACallEndPushTellsCallKitBeforeTheCleanup() async throws {
        final class Flag {
            var isSet = false
        }
        let callKit = FakeCallKit()
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], callKit: callKit)
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(contact.rawValue), "video": false])
        await waitUntil { await MainActor.run { model.hasCallKitCall } }
        let callID = try XCTUnwrap(model.call?.callKitID)
        let locked = Flag()
        model.onCallOver = {
            try? await Task.sleep(for: .milliseconds(500))
            locked.isSet = true
        }
        let end = AppCallEndPush(account: account.rawValue, caller: contact.rawValue, sessionID: "tk-1", reason: .elsewhere)
        let held = await model.endRingFromPush(end)
        XCTAssertFalse(held)
        XCTAssertTrue(callKit.reports.contains(.ended(callID, .answeredElsewhere)), "\(callKit.reports)")
        XCTAssertFalse(locked.isSet, "the report waited for the store's lock")
        await waitUntil { await MainActor.run { model.call == nil } }
        let ends = callKit.reports.filter { $0 == .ended(callID, .answeredElsewhere) || $0 == .ended(callID, .failed) }
        XCTAssertEqual(ends.count, 1, "told once: \(callKit.reports)")
    }
}

extension CallRingTests {
    func testAStoreThatIsGoneLeavesNoCallersOnTheDevice() async throws {
        let (runtime, _) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var mirror = CallerMirror()
        mirror.set(account: account.rawValue, rows: [roster(contact.rawValue, name: "Ann")])
        try mirror.save(to: url)

        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: CallKitController(), callersURL: url)
        model.forgetCallers()
        XCTAssertEqual(CallerMirror.load(from: url), CallerMirror())
    }
}

// MARK: - Roster pushes
extension CallRingTests {
    func testABurstOfRosterPushesIsTheReadInFlightAndOneMore() async throws {
        let (_, transport) = try await makeModel(mirror: [contact.rawValue])
        transport.answerRequests { frame in frame.module == "roster" ? nil : "" }
        for index in 0 ..< 5 {
            transport.emit("roster", "Changed", ["acc": .string(account.rawValue), "action": "set", "jid": .string("c\(index)@example.org")])
        }
        await waitUntil { transport.sentMethods.contains("roster get") }
        try await Task.sleep(for: .milliseconds(300))
        let held = try XCTUnwrap(transport.sent.first { $0.module == "roster" }?.token)
        transport.answerRequests { _ in .array([]) }
        transport.answer(held, .array([]))
        await waitUntil { transport.sentMethods.filter { $0 == "roster get" }.count == 2 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(transport.sentMethods.filter { $0 == "roster get" }.count, 2)
    }
}

// MARK: - The stranger rule kept for a cold start
extension CallRingTests {
    func testTheStrangerRuleIsKeptForAPushBeforeTheNextRead() async throws {
        let (model, _) = try await makeModel(mirror: [contact.rawValue])
        let push = AppCallPush(sender: stranger.rawValue, sessionID: "tk-1", media: [.audio], name: nil, account: account.rawValue)
        XCTAssertTrue(model.isStrangerPush(push, peer: stranger), "nothing read yet: the private value")
        model.setCallsFromStrangers(["Me@Example.org": true])
        model.setCallsFromStrangers([:])
        XCTAssertFalse(model.isStrangerPush(push, peer: stranger), "an account not in a read keeps its value")
        let (runtime, _) = try await makeRuntime()
        let next = CallsModel(runtime: runtime, logger: AppLogger(), callKit: FakeCallKit(), callersURL: model.callersURL)
        XCTAssertFalse(next.isStrangerPush(push, peer: stranger), "a cold start from a push rings by the last read")
        next.setCallsFromStrangers([account.rawValue: false])
        XCTAssertEqual(CallerMirror.load(from: model.callersURL).callsFromStrangers, [account.rawValue: false], "a later read rules")
    }

    func testTheStrangerRuleGoesWithItsAccount() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        model.setCallsFromStrangers([account.rawValue: true, "other@example.org": true])
        let removed = account.rawValue
        transport.emit("account", "Removed", ["acc": .string(removed)])
        await waitUntil { await MainActor.run { model.callers.callsFromStrangers[removed] == nil } }
        XCTAssertEqual(CallerMirror.load(from: model.callersURL).callsFromStrangers, ["other@example.org": true])
        model.forgetCallers()
        XCTAssertEqual(CallerMirror.load(from: model.callersURL), CallerMirror())
    }

    func testAMirrorFromBeforeTheStrangerRuleKeepsItsRoster() throws {
        let data = Data(#"{"accounts":{"me@example.org":{"ann@example.org":"Ann"}}}"#.utf8)
        let mirror = try JSONDecoder().decode(CallerMirror.self, from: data)
        XCTAssertEqual(mirror.name(contact.rawValue, account: account.rawValue), "Ann")
        XCTAssertTrue(mirror.callsFromStrangers.isEmpty)
        XCTAssertFalse(mirror.letsStrangersRing(account: account.rawValue))
        XCTAssertFalse(mirror.letsStrangersRing(account: ""), "no account read: none lets one ring")
    }
}

extension CallSnapshot {
    /// how the call ended, once it has
    var outcome: CallOutcome? {
        if case .ended(let end) = phase { return end.outcome }
        return nil
    }
}

extension CallRingTests {
    /// `calls list` asked at a sign-in and never answered holds no call back, neither its ring nor its end
    func testAnUnansweredCallsListHoldsNoRing() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        let answers = transport.onSend
        transport.onSend = { frame in
            if frame.module != "calls" || frame.method != "list" { answers?(frame) }
        }
        transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "connected"])
        await waitUntil { !transport.calls("calls", "list").isEmpty }
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(contact.rawValue), "video": false])
        await waitUntil { await MainActor.run { model.call?.id == "tk-1" } }
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-1", "outcome": "missed"])
        await waitUntil { await MainActor.run { !model.hasLiveCall } }

        // the late answer still has the call ringing: it is over
        transport.answer(try XCTUnwrap(transport.last("calls", "list")?.token), [
            ["sid": "tk-1", "peer": .string(contact.rawValue), "direction": "incoming", "state": "ringing"]
        ])
        await settle()
        XCTAssertFalse(model.hasLiveCall)
    }
}
