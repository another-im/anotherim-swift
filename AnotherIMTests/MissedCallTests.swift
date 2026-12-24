import CallKit
import Foundation
import XCTest
@testable import AnotherIM

/// A call that rang here and nobody answered is told to whoever posts its notice (`CallsModel.onMissedCall`), once
/// and only then: libtacky's call session, all there is while the messages are closed, tells of no missed call, and
/// the tester's phone showed nothing after a caller gave up.
@MainActor
final class MissedCallTests: XCTestCase {
    private let account = "me@example.org"
    private let contact = "ann@example.org"

    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var rings: [CallsModel.MissedRing] = []

        var all: [CallsModel.MissedRing] { lock.withLock { rings } }

        func add(_ ring: CallsModel.MissedRing) {
            lock.withLock { rings.append(ring) }
        }
    }

    private struct Rig {
        let model: CallsModel
        let transport: FakeTransport
        let callKit: FakeCallKit
        let told: Told
    }

    /// a started model in storage `call`, the roster's mirror naming the contact
    private func makeModel(name: String = "Ann Lee") async throws -> Rig {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var callers = CallerMirror()
        let row = RosterItem(.object(["jid": .string(contact), "name": .string(name), "subscription": "both", "ask": "", "approved": false, "groups": []]))
        callers.set(account: account, rows: [row])
        try callers.save(to: url)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.module == "roster", frame.method == "get" {
                transport.fail(token, "roster get: the main tier is closed (storage `call`)")
            } else {
                transport.answer(token, "")
            }
        }
        let callKit = FakeCallKit()
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit, callersURL: url)
        model.microphonePermission = { true }
        let told = Told()
        model.onMissedCall = { told.add($0) }
        await model.start()
        addTeardownBlock { await model.stop() }
        return Rig(model: model, transport: transport, callKit: callKit, told: told)
    }

    private func rings(_ rig: Rig, _ sid: String, video: Bool = false) async {
        rig.transport.emit("calls", "Incoming", ["acc": .string(account), "sid": .string(sid), "from": .string(contact + "/phone"), "video": .bool(video)])
        await waitUntil(timeout: .seconds(15)) { await MainActor.run { rig.model.call?.id == sid && rig.model.call?.isKnownToCallKit == true } }
    }

    private func ended(_ rig: Rig, _ sid: String, _ outcome: String) async {
        rig.transport.emit("calls", "Ended", ["acc": .string(account), "sid": .string(sid), "outcome": .string(outcome), "direction": "in", "duration_ms": 0, "video": false])
        await waitUntil { await MainActor.run { rig.model.call == nil } }
        await settle()
    }

    func testACallerWhoGivesUpLeavesAMissedCall() async throws {
        let rig = try await makeModel()
        await rings(rig, "tk-1", video: true)
        await ended(rig, "tk-1", "missed")
        XCTAssertEqual(rig.told.all, [CallsModel.MissedRing(sid: "tk-1", account: account, peer: contact, video: true, name: "Ann Lee")])
    }

    func testACallerTheRosterDoesNotNameIsToldWithoutAName() async throws {
        let rig = try await makeModel(name: "")
        await rings(rig, "tk-1")
        await ended(rig, "tk-1", "missed")
        XCTAssertEqual(rig.told.all.map(\.name), [""], "the address is no name: the notice says its local part")
    }

    func testACallTakenOrDeclinedOnAnotherDeviceIsNotMissed() async throws {
        let rig = try await makeModel()
        await rings(rig, "tk-1")
        await ended(rig, "tk-1", "other_device")
        XCTAssertTrue(rig.told.all.isEmpty)
    }

    func testACallDeclinedHereIsNotMissed() async throws {
        let rig = try await makeModel()
        await rings(rig, "tk-1")
        let callID = try XCTUnwrap(rig.model.call?.callKitID)
        rig.callKit.deliver(.action(.end, callID, UUID()))
        await waitUntil { rig.transport.sentMethods.contains("calls reject") }
        await waitUntil { await MainActor.run { rig.model.call == nil } }
        // the backend's own word of the end, after ours
        rig.transport.emit("calls", "Ended", ["acc": .string(account), "sid": "tk-1", "outcome": "declined", "direction": "in", "duration_ms": 0, "video": false])
        await settle()
        XCTAssertTrue(rig.told.all.isEmpty)
    }

    func testACallAnsweredHereThatEndsIsNotMissed() async throws {
        let rig = try await makeModel()
        await rings(rig, "tk-1")
        let callID = try XCTUnwrap(rig.model.call?.callKitID)
        rig.callKit.deliver(.action(.answer, callID, UUID()))
        await waitUntil { rig.transport.sentMethods.contains("calls accept") }
        // the caller hangs up while it connects: libtacky may still call that missed
        rig.transport.emit("calls", "Ended", ["acc": .string(account), "sid": "tk-1", "outcome": "missed", "direction": "in", "duration_ms": 0, "video": false])
        await waitUntil { await MainActor.run { rig.model.call?.isLive != true } }
        await settle()
        XCTAssertTrue(rig.told.all.isEmpty, "the person took it")
    }

    // a ring only the push started, the backend never having heard the call

    private func pushed(_ rig: Rig, _ sid: String) async -> Bool {
        await rig.model.reportIncomingVoIPPush(AppCallPush(sender: contact, sessionID: sid, media: [.audio], name: "Ann", account: account))
    }

    func testAPushedRingTheCallerGaveUpIsMissed() async throws {
        let rig = try await makeModel()
        let rang = await pushed(rig, "tk-p")
        XCTAssertTrue(rang)
        _ = await rig.model.endRingFromPush(AppCallEndPush(account: account, caller: contact, sessionID: "tk-p", reason: .retracted))
        await settle()
        XCTAssertEqual(rig.told.all, [CallsModel.MissedRing(sid: "tk-p", account: account, peer: contact, video: false, name: "Ann Lee")])
    }

    func testAPushedRingAnotherDeviceTookIsNotMissed() async throws {
        let rig = try await makeModel()
        _ = await pushed(rig, "tk-p")
        _ = await rig.model.endRingFromPush(AppCallEndPush(account: account, caller: contact, sessionID: "tk-p", reason: .elsewhere))
        await settle()
        XCTAssertTrue(rig.told.all.isEmpty)
    }

    func testAPushedRingThePersonDeclinedIsNotMissed() async throws {
        let rig = try await makeModel()
        _ = await pushed(rig, "tk-p")
        let callID = try XCTUnwrap(rig.callKit.ringing.first)
        rig.callKit.deliver(.action(.end, callID, UUID()))
        await waitUntil { await MainActor.run { !rig.model.hasCallKitCall } }
        _ = await rig.model.endRingFromPush(AppCallEndPush(account: account, caller: contact, sessionID: "tk-p", reason: .retracted))
        await settle()
        XCTAssertTrue(rig.told.all.isEmpty)
    }

    func testAPushedRingTheArchiveShowsRetractedIsMissed() async throws {
        let rig = try await makeModel()
        _ = await pushed(rig, "tk-p")
        // at connect the backend reads the propose and its retract together: `Ended`, and never `Incoming`
        rig.transport.emit("calls", "Ended", ["acc": .string(account), "sid": "tk-p", "outcome": "missed", "direction": "in", "duration_ms": 0, "video": false])
        await waitUntil { await MainActor.run { !rig.model.hasCallKitCall } }
        await settle()
        XCTAssertEqual(rig.told.all.map(\.sid), ["tk-p"])
    }
}
