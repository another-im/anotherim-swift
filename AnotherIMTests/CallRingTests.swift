import CallKit
import Foundation
import XCTest
@testable import AnotherIM

/// A ring that ends wherever it is ended: the backend's `calls Ended` told
/// to CallKit with the reason it means, a pushed ring nothing confirms given
/// up, a sid that was over never rung again by a push for it; and the call
/// tier's stranger rule, which reads the roster's mirror, and the one call's
/// slot taken before a second tap can.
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
        model.setCallsFromUnknownEnabled(false)
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(contact.rawValue), "video": false])
        await waitUntil(timeout: .seconds(15)) { await MainActor.run { model.activeCall?.id == "tk-1" } || transport.sentMethods.contains("calls reject") }
        XCTAssertFalse(Self.declines(transport), "a contact was declined: \(transport.sentMethods)")
    }

    func testAStrangerIsDeclinedWhenTheRosterIsNotServed() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue])
        model.setCallsFromUnknownEnabled(false)
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(stranger.rawValue), "video": false])
        await waitUntil(timeout: .seconds(15)) { Self.declines(transport) }
        XCTAssertNil(model.activeCall)
    }

    func testAPushIsAStrangersOnlyWhenNeitherTheServerNorTheMirrorNamesTheCaller() async throws {
        let (model, _) = try await makeModel(mirror: [contact.rawValue])
        let fromStranger = AppCallPush(sender: stranger.rawValue, sessionID: "tk-1", media: [.audio], name: nil, account: account.rawValue)
        let fromContact = AppCallPush(sender: contact.rawValue, sessionID: "tk-2", media: [.audio], name: nil, account: account.rawValue)
        let named = AppCallPush(sender: stranger.rawValue, sessionID: "tk-3", media: [.audio], name: "Eve", account: account.rawValue)
        XCTAssertFalse(model.isStrangerPush(fromStranger, peer: stranger), "the rule is off")
        model.setCallsFromUnknownEnabled(false)
        XCTAssertTrue(model.isStrangerPush(fromStranger, peer: stranger))
        XCTAssertFalse(model.isStrangerPush(fromContact, peer: contact))
        XCTAssertFalse(model.isStrangerPush(named, peer: stranger), "the server's roster names the caller")
    }

    // MARK: - One call placed at a time

    func testADoubleTapPlacesOneCall() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        let peer = contact
        let owner = account
        let first = Task { await model.startCall(to: peer, account: owner, video: false) }
        let second = Task { await model.startCall(to: peer, account: owner, video: false) }
        await first.value
        await second.value
        XCTAssertEqual(transport.sentMethods.filter { $0 == "calls start" }.count, 1)
        XCTAssertNotNil(model.notice, "the second tap is told a call is on")
        XCTAssertEqual(model.activeCall?.id, "tk-out")
    }

    func testARefusedPermissionFreesTheSlot() async throws {
        let (model, transport) = try await makeModel(mirror: [contact.rawValue], startSid: "tk-out")
        model.checkPermissions = { _ in CallPermissionResult(microphone: false, camera: true) }
        await model.startCall(to: contact, account: account, video: false)
        XCTAssertFalse(model.hasLiveCall)
        model.checkPermissions = { _ in CallPermissionResult(microphone: true, camera: true) }
        await model.startCall(to: contact, account: account, video: false)
        XCTAssertEqual(transport.sentMethods.filter { $0 == "calls start" }.count, 1)
    }

    // MARK: - Helpers

    /// A started model over a fake backend in storage `call`: `roster get`
    /// refused, as libtacky refuses it there, and the mirror holding
    /// `mirror` for the account.
    private func makeModel(mirror: [String], startSid: String = "tk-out") async throws -> (CallsModel, FakeTransport) {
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

            default:
                transport.answer(token, "")
            }
        }
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: CallKitController(), callersURL: url)
        model.checkPermissions = { _ in CallPermissionResult(microphone: true, camera: true) }
        model.start()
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
