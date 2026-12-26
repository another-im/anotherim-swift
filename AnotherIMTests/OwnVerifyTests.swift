@testable import AnotherIM
import XCTest

private func session(_ sid: String, device: Int = 7, role: String = "initiator", state: String = "waiting", reason: String = "") -> JSONValue {
    [
        "sid": .string(sid), "device": .number(Double(device)), "role": .string(role), "state": .string(state),
        "reason": .string(reason), "label": "Laptop", "fingerprint": "ab", "own_fingerprint": "cd", "own_device": 1,
        "emoji": .array([]), "names": .array([]), "uri": "", "by": "", "resource": "",
        "confirmed": false, "peer_confirmed": false, "mutual": false
    ]
}

private func ownDevice(_ id: Int, online: Bool) -> JSONValue {
    ["device": .number(Double(id)), "trust": "undecided", "active": true, "fingerprint": "ab", "label": "Phone", "online": .bool(online)]
}

private final class VerifyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: JSONValue
    init(_ value: JSONValue) { stored = value }
    var value: JSONValue {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@MainActor
final class OwnVerifyTests: XCTestCase {
    private let me = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func event(_ name: String, _ args: JSONValue) -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "verify", name: name, args: args))
    }

    private func sessionEvent(_ value: JSONValue) -> XMPPEvent {
        guard case .object(var fields) = value else { return event("Session", value) }
        fields["acc"] = "me@example.org"
        return event("Session", .object(fields))
    }

    func testVerifyStartsASessionAndItsEventsMoveItOn() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in frame.method == "start" ? session("s1") : .array([]) }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(me, device: 7)
        XCTAssertEqual(verify.shown?.session.sid, "s1")
        XCTAssertEqual(verify.shown?.isRunning, true)
        XCTAssertEqual(verify.shown?.deviceName, "Laptop")

        verify.handle(sessionEvent(session("s1", state: "ready")))
        XCTAssertEqual(verify.shown?.session.state, "ready")

        verify.handle(sessionEvent(session("other", device: 9, role: "responder", state: "ready")))
        XCTAssertEqual(verify.shown?.session.sid, "s1", "a running comparison is not taken over by another device's")

        verify.handle(sessionEvent(session("s1", state: "cancelled", reason: "timeout")))
        XCTAssertEqual(verify.shown?.isRunning, false)
        XCTAssertEqual(DeviceVerifySheet.reason(try XCTUnwrap(verify.shown?.session)), "The other device didn’t answer")
    }

    func testAnotherDevicesRequestOpensTheSheetAndAnEndedOneDoesNot() async throws {
        let (backend, _) = try await makeBackend()
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        verify.handle(sessionEvent(session("old", role: "responder", state: "cancelled", reason: "peer")))
        XCTAssertNil(verify.shown)
        verify.handle(sessionEvent(session("ours", role: "initiator", state: "waiting")))
        XCTAssertNil(verify.shown, "a session this device did not ask for on screen is not opened by its echo")
        verify.handle(sessionEvent(session("s2", role: "responder", state: "ready")))
        XCTAssertEqual(verify.shown?.session.sid, "s2")
    }

    func testClosingARunningSessionCancelsItAndShowsTheOneThatWaited() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            switch frame.method {
            case "start": session("s1")
            case "cancel": session("s1", state: "cancelled", reason: "user")
            case "sessions": .array([session("s1", state: "cancelled"), session("s3", device: 9, role: "responder", state: "ready")])
            default: .array([])
            }
        }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(me, device: 7)
        await verify.close()
        XCTAssertEqual(transport.last("verify", "cancel")?.args["reason"], "user")
        XCTAssertEqual(transport.last("verify", "cancel")?.args["sid"], "s1")
        XCTAssertEqual(verify.shown?.session.sid, "s3")

        verify.handle(sessionEvent(session("s3", device: 9, role: "responder", state: "done")))
        await verify.close()
        XCTAssertEqual(transport.calls("verify", "cancel").count, 1, "an ended session is not cancelled")
    }

    func testTheReminderNamesOnlineUndecidedDevicesUntilHiddenOrDecided() async throws {
        let (backend, transport) = try await makeBackend()
        let list = VerifyBox(.array([ownDevice(7, online: true), ownDevice(8, online: false)]))
        transport.answerRequests { frame in frame.method == "undecided" ? list.value : .array([]) }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        XCTAssertNil(verify.reminder)
        await verify.readUndecided(me)
        XCTAssertEqual(verify.reminder?.devices.map(\.device), [7], "an offline device is not reminded of")
        XCTAssertEqual(OwnVerifyStrip.title(1), "Unverified device")
        XCTAssertEqual(OwnVerifyStrip.subtitle(try XCTUnwrap(verify.reminder), accounts: 1), "Phone")

        verify.hide(try XCTUnwrap(verify.reminder))
        XCTAssertNil(verify.reminder)

        // seen online again: told once more
        verify.handle(event("Undecided", ["acc": "me@example.org", "devices": .array([ownDevice(7, online: true)])]))
        await waitUntil { await MainActor.run { verify.reminder != nil } }

        // decided about: the list is read again and the reminder goes
        list.value = JSONValue.array([])
        verify.handle(XMPPEvent(TackyEvent(module: "omemo", name: "TrustChanged", args: [
            "acc": "me@example.org", "jid": "me@example.org", "device": 7
        ])))
        await waitUntil { await MainActor.run { verify.reminder == nil } }
    }

    func testDeclineRefusesTheDeviceAndALockForgetsEverything() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            frame.method == "start" ? session("s1") : frame.method == "undecided" ? .array([ownDevice(7, online: true)]) : .array([])
        }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        let taken = await verify.decline(me, device: 7, fingerprint: "ab")
        XCTAssertTrue(taken)
        XCTAssertEqual(transport.last("omemo", "trust")?.args["fingerprint"], "ab")
        XCTAssertEqual(transport.last("omemo", "trust")?.args["state"], "untrusted")
        XCTAssertEqual(transport.last("omemo", "trust")?.args["jid"], "me@example.org")

        try await verify.start(me, device: 7)
        await verify.readUndecided(me)
        XCTAssertNil(verify.reminder, "the device being compared is not reminded of")
        verify.handle(XMPPEvent(TackyEvent(module: "storage", name: "Locked", args: [:])))
        XCTAssertNil(verify.shown)
        XCTAssertTrue(verify.undecided.isEmpty)
    }

    func testTheAnsweringDeviceIsNotToldToOpenTheOther() {
        XCTAssertEqual(DeviceVerifySheet.waitingTitle(role: "initiator"), "Open the app on the other device")
        XCTAssertEqual(DeviceVerifySheet.waitingTitle(role: "responder"), "Connecting to the other device")
    }
}
