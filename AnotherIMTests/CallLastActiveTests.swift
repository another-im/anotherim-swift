import Foundation
import XCTest
@testable import AnotherIM

/// what contacts see of our last active time around a call that came while the app was away: moved by the person's own
/// act on it, never by a ring
extension TieredPinGateTests {
    private nonisolated static let me = "me@example.org"
    private nonisolated static let ann = "ann@example.org"
    private nonisolated static let sid = "tk-1"
    private static let left = Date(timeIntervalSince1970: 1_700_000_000)
    private static let kept = [me: IdleReport.microseconds(left)]

    private struct Phone {
        let env: AppEnvironment
        let calls: CallsModel
        let transport: FakeTransport
        let store: TieredStore

        /// every idle time said, 0 for in use
        var said: [Int64] {
            transport.calls("presence", "set_idle").compactMap(\.args["since"].int64Value)
        }
    }

    /// the app away with its store locked, as a voip push finds it
    private func phone(left: Date? = left, sharing: Bool = true, split: Bool = true) async throws -> Phone {
        let store = TieredStore(status: "locked", split: split)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "account list": transport.answer(token, [.string(Self.me)])
            case "account get": transport.answer(token, ["jid": .string(Self.me), "enabled": true])
            case "setting privacy_status": transport.answer(token, PrivacyFixture.status(sharing ? ["send_idle"] : []))
            default: answer?(frame)
            }
        }
        env.afterCallSuspendGrace = .zero
        await env.bootstrap()
        IdleReport.shared.forget()
        addTeardownBlock { await IdleReport.shared.forget() }
        if let left {
            await IdleReport.shared.wentAway(at: left, accounts: [Self.me], inCall: false, api: nil)
        }
        let calls = try XCTUnwrap(env.calls)
        calls.microphonePermission = { true }
        transport.clear()
        return Phone(env: env, calls: calls, transport: transport, store: store)
    }

    /// the push's ring, the backend brought up for it
    private func ring(_ phone: Phone) async throws -> UUID {
        let callID = UUID()
        var push = CallsModel.PendingVoIPPush(callKitID: callID, peer: try BareJID(Self.ann), isVideo: false)
        push.isVouched = true
        phone.calls.pendingVoIPPushes[Self.sid] = push
        await phone.env.prepareForIncomingVoIPPush()
        // the backend says the store opened, and the choices are read
        await phone.env.refreshAppState()
        return callID
    }

    /// the caller's propose, heard over the connection
    private func propose(_ phone: Phone) async {
        phone.transport.emit("calls", "Incoming", ["acc": .string(Self.me), "sid": .string(Self.sid), "from": .string(Self.ann), "video": false])
        await waitUntil { await MainActor.run { phone.calls.call?.id == Self.sid } }
    }

    private func end(_ phone: Phone, _ outcome: String) async {
        phone.transport.emit("calls", "Ended", ["acc": .string(Self.me), "sid": .string(Self.sid), "outcome": .string(outcome)])
        await over(phone)
    }

    /// no call left, and all that follows one done
    private func over(_ phone: Phone) async {
        await waitUntil { await MainActor.run { !phone.calls.hasLiveCall } }
        try? await Task.sleep(for: .milliseconds(200))
    }

    private func assertNow(_ since: Int64?, from start: Date, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(since ?? 0, IdleReport.microseconds(start), file: file, line: line)
    }

    // MARK: - Nobody touched the phone

    func testAColdRingConnectsWithTheTimeThePersonLeft() async throws {
        let phone = try await phone()
        _ = try await ring(phone)
        let order = phone.transport.sentMethods
        XCTAssertLessThan(
            try XCTUnwrap(order.firstIndex(of: "presence set_idle")),
            try XCTUnwrap(order.firstIndex(of: "conn resume"))
        )
        XCTAssertEqual(phone.said, [IdleReport.microseconds(Self.left)])
    }

    func testAnUnansweredCallLeavesTheTimeAsItWas() async throws {
        let phone = try await phone()
        _ = try await ring(phone)
        await propose(phone)
        await end(phone, "missed")
        XCTAssertEqual(phone.store.status, "locked")
        XCTAssertEqual(phone.said, [IdleReport.microseconds(Self.left)])
        XCTAssertEqual(IdleReport.shared.stamps, Self.kept)
    }

    func testAnUnansweredCallWithTheStoreStillOpenLeavesTheTimeAsItWas() async throws {
        let phone = try await phone()
        _ = await phone.env.unlockWithDevice()
        await phone.env.refreshAppState()
        _ = try await ring(phone)
        await propose(phone)
        await end(phone, "missed")
        await waitUntil { phone.transport.calls("conn", "suspend").count == 1 }
        XCTAssertEqual(phone.said, [IdleReport.microseconds(Self.left)])
        XCTAssertEqual(IdleReport.shared.stamps, Self.kept)
    }

    func testACallTheCallerCancelledLeavesTheTimeAsItWas() async throws {
        let phone = try await phone()
        _ = try await ring(phone)
        _ = await phone.calls.endRingFromPush(AppCallEndPush(account: Self.me, caller: Self.ann, sessionID: Self.sid, reason: .retracted))
        await over(phone)
        XCTAssertEqual(phone.said, [IdleReport.microseconds(Self.left)])
        XCTAssertEqual(IdleReport.shared.stamps, Self.kept)
    }

    func testAPushThatRangOutLeavesTheTimeAsItWas() async throws {
        let phone = try await phone()
        _ = try await ring(phone)
        phone.calls.expirePendingVoIPPush(Self.sid)
        await over(phone)
        XCTAssertEqual(IdleReport.shared.stamps, Self.kept)
    }

    func testAColdRingWithNoTimeKeptSaysNone() async throws {
        let phone = try await phone(left: nil)
        _ = try await ring(phone)
        await propose(phone)
        await end(phone, "missed")
        XCTAssertEqual(phone.said, [])
        XCTAssertEqual(IdleReport.shared.stamps, [:])
    }

    func testASceneBuiltUnderARingIsNotThePersonLeaving() async throws {
        let phone = try await phone()
        _ = try await ring(phone)
        await phone.env.handleScenePhase(.background)
        XCTAssertEqual(IdleReport.shared.stamps, Self.kept)
    }

    // MARK: - The person's own act

    func testAnAnsweredCallIsInUseWhileOnAndLastActiveAsItEnds() async throws {
        let phone = try await phone()
        let callID = try await ring(phone)
        await phone.calls.handleCallKitAction(.answer, callID: callID, actionID: UUID())
        await propose(phone)
        await waitUntil { phone.transport.sentMethods.contains("calls accept") }
        XCTAssertEqual(phone.said, [IdleReport.microseconds(Self.left), 0])
        XCTAssertEqual(IdleReport.shared.stamps, [:])

        let hungUp = Date()
        await end(phone, "ended")
        XCTAssertEqual(phone.store.status, "locked", "kept though the store is locked again")
        assertNow(IdleReport.shared.stamps[Self.me], from: hungUp)
    }

    func testADeclinedCallIsThePersonNow() async throws {
        let phone = try await phone()
        let callID = try await ring(phone)
        await propose(phone)
        let start = Date()
        await phone.calls.handleCallKitAction(.end, callID: callID, actionID: UUID())
        await over(phone)
        assertNow(IdleReport.shared.stamps[Self.me], from: start)
        XCTAssertFalse(phone.said.contains(0), "never shown as in use")
    }

    func testACallDeclinedBeforeTheStoreOpensIsKeptAsNow() async throws {
        let phone = try await phone(split: false)
        let callID = try await ring(phone)
        let start = Date()
        await phone.calls.handleCallKitAction(.end, callID: callID, actionID: UUID())
        await over(phone)
        XCTAssertEqual(phone.said, [])
        assertNow(IdleReport.shared.stamps[Self.me], from: start)
    }

    func testACallPlacedAndLeftIsInUseUntilItEnds() async throws {
        let phone = try await phone()
        _ = await phone.env.unlockWithDevice()
        await phone.env.handleScenePhase(.active)
        phone.calls.setCall(CallSnapshot(
            id: Self.sid, callKitID: UUID(), account: try BareJID(Self.me), peer: try BareJID(Self.ann), name: "Ann",
            direction: .outgoing, phase: .live, isKnownToCallKit: true
        ))
        await phone.env.handleScenePhase(.background)
        XCTAssertEqual(IdleReport.shared.stamps, [:])

        phone.transport.clear()
        let hungUp = Date()
        await end(phone, "ended")
        await waitUntil { phone.transport.calls("conn", "suspend").count == 1 }
        XCTAssertEqual(phone.said.count, 1)
        assertNow(phone.said.first, from: hungUp)
    }

    func testLeavingUnderARingIsWhenThePersonLeft() async throws {
        let phone = try await phone()
        _ = await phone.env.unlockWithDevice()
        await phone.env.handleScenePhase(.active)
        _ = try await ring(phone)
        await propose(phone)
        await phone.env.handleScenePhase(.background)
        let stamps = IdleReport.shared.stamps
        XCTAssertNotNil(stamps[Self.me])
        await end(phone, "missed")
        XCTAssertEqual(IdleReport.shared.stamps, stamps)
    }

    func testAnAccountThatDoesNotShareItSaysNothing() async throws {
        let phone = try await phone(left: nil, sharing: false)
        let callID = try await ring(phone)
        await phone.calls.handleCallKitAction(.answer, callID: callID, actionID: UUID())
        await propose(phone)
        await end(phone, "ended")
        XCTAssertEqual(phone.said, [])
        XCTAssertEqual(IdleReport.shared.stamps, [:])
    }
}
