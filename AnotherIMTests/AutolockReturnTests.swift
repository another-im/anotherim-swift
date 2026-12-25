import XCTest
@testable import AnotherIM

/// the auto-lock on the way back to the front (`autolockIfAway`)
extension TieredPinGateTests {
    /// what `storage info` answers on the way back
    private enum Delay {
        case seconds(Int), refused, silent
    }

    private struct CameBack {
        let env: AppEnvironment
        let transport: FakeTransport
        let store: TieredStore
    }

    /// past the gate with the app open and the auto-lock `known` to the app (nil: a backend that never said it), then
    /// away and back with `delay` answered to the question on the way back
    private func comeBack(_ delay: Delay, known: Int? = nil, away: Duration = .zero) async -> CameBack {
        let store = TieredStore(status: "locked", split: false)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        let answer = transport.onSend
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.handleScenePhase(.active)
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(store.status, "unlocked")
        if let known {
            let refused = await env.setAutolock(seconds: known)
            XCTAssertNil(refused)
        }
        await env.handleScenePhase(.background)
        XCTAssertTrue(env.noticeTaps.isHeld, "a tap waits for the auto-lock's say")
        try? await Task.sleep(for: away)

        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token, frame.module == "storage", frame.method == "info" else {
                answer?(frame)
                return
            }
            switch delay {
            case .seconds(let seconds): transport.answer(token, ["slots": ["device"], "autolock": .number(Double(seconds))])
            case .refused: transport.fail(token, "busy")
            case .silent: break
            }
        }
        transport.clear()
        return CameBack(env: env, transport: transport, store: store)
    }

    func testNoAnswerAboutAnAutolockNeverHeardLocks() async {
        let app = await comeBack(.refused)
        let env = app.env
        await env.handleScenePhase(.active)
        XCTAssertEqual(app.transport.calls("storage", "lock").count, 1)
        XCTAssertEqual(app.store.status, "locked")
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertEqual(env.rootState, .locked)
    }

    func testTheAutolockLocksAfterItsDelayAndNotBefore() async {
        let early = await comeBack(.seconds(60), known: 60)
        await early.env.handleScenePhase(.active)
        XCTAssertTrue(early.env.pinGatePassed)
        XCTAssertEqual(early.store.status, "unlocked")
        XCTAssertFalse(early.env.noticeTaps.isHeld)

        let never = await comeBack(.seconds(0), known: 0)
        await never.env.handleScenePhase(.active)
        XCTAssertTrue(never.env.pinGatePassed, "0 is off")
        XCTAssertEqual(never.store.status, "unlocked")

        let late = await comeBack(.seconds(1), known: 1, away: .milliseconds(1100))
        await late.env.handleScenePhase(.active)
        XCTAssertFalse(late.env.pinGatePassed)
        XCTAssertEqual(late.store.status, "locked")
        XCTAssertEqual(late.env.rootState, .locked)
    }

    /// a tester's phone: back after 28 s, the backend at work on what had come answered `storage info` after 17 s, the
    /// ten given it ran out and the store was locked, well within the delay
    func testABackendSlowToAnswerCostsNoUnlockWithinTheDelay() async throws {
        let app = await comeBack(.silent, known: 60)
        let (env, transport) = (app.env, app.transport)
        await env.handleScenePhase(.active)
        XCTAssertTrue(env.pinGatePassed, "judged by the app's own count, no answer waited for")
        XCTAssertNotEqual(env.rootState, .locked)
        XCTAssertFalse(env.noticeTaps.isHeld)
        XCTAssertEqual(transport.calls("storage", "lock").count, 0)

        // the answer, when it comes, changes nothing
        await waitUntil { transport.calls("storage", "info").count == 1 }
        transport.answer(try XCTUnwrap(transport.calls("storage", "info").first?.token), ["slots": ["device"], "autolock": 60])
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(app.store.status, "unlocked")
    }

    func testPastTheDelayItLocksWithoutWaitingForTheBackend() async {
        // a backend that would say the lock is off: it is not asked, the delay the app knew was past
        let app = await comeBack(.seconds(0), known: 1, away: .milliseconds(1100))
        await app.env.handleScenePhase(.active)
        XCTAssertFalse(app.env.pinGatePassed)
        XCTAssertEqual(app.store.status, "locked")
        XCTAssertEqual(app.env.rootState, .locked)
    }

    /// `storage lock` held back, and what is to answer it
    private func holdingTheLock(_ transport: FakeTransport) -> (held: HeldStatus, answer: (@Sendable (FakeTransport.SentFrame) -> Void)?) {
        let answer = transport.onSend
        let held = HeldStatus()
        transport.onSend = { frame in
            if frame.module == "storage", frame.method == "lock", held.frame == nil { held.frame = frame } else { answer?(frame) }
        }
        return (held, answer)
    }

    func testPastTheDelayTheLockScreenComesBeforeTheBackendHasLockedAndAnUnlockWaitsForIt() async throws {
        let app = await comeBack(.seconds(1), known: 1, away: .milliseconds(1100))
        let (env, transport) = (app.env, app.transport)
        let (held, answer) = holdingTheLock(transport)
        let back = Task { await env.handleScenePhase(.active) }
        await waitUntil { held.frame != nil }
        XCTAssertEqual(env.rootState, .locked)
        XCTAssertFalse(env.pinGatePassed)

        let unlocking = Task { await env.unlockWithDevice() }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.calls("storage", "unlock").count, 0, "not before the store is locked")
        XCTAssertFalse(env.pinGatePassed)
        answer?(try XCTUnwrap(held.frame))
        let refusal = await unlocking.value
        await back.value
        XCTAssertNil(refusal)
        XCTAssertEqual(app.store.status, "unlocked")
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertNotEqual(env.rootState, .locked)
    }

    func testADelayTheBackendSaysShorterShowsTheLockScreenBeforeItHasLocked() async throws {
        let app = await comeBack(.seconds(1), known: 60, away: .milliseconds(1100))
        let (held, answer) = holdingTheLock(app.transport)
        await app.env.handleScenePhase(.active)
        await waitUntil { held.frame != nil }
        XCTAssertEqual(app.env.rootState, .locked)
        answer?(try XCTUnwrap(held.frame))
        await waitUntil { app.store.status == "locked" }
    }

    func testALockTheBackendRefusesEndsLocked() async throws {
        let app = await comeBack(.seconds(1), known: 1, away: .milliseconds(1100))
        let (held, _) = holdingTheLock(app.transport)
        let back = Task { await app.env.handleScenePhase(.active) }
        await waitUntil { held.frame != nil }
        app.transport.fail(try XCTUnwrap(held.frame?.token), "busy")
        await back.value
        XCTAssertEqual(app.env.rootState, .locked)
        XCTAssertFalse(app.env.pinGatePassed)
    }

    func testABackendThatRefusesTheQuestionBesideTheReturnLocks() async {
        let app = await comeBack(.refused, known: 60)
        let env = app.env
        await env.handleScenePhase(.active)
        await waitUntil { app.store.status == "locked" }
        XCTAssertFalse(env.pinGatePassed, "it says nothing of being open")
        XCTAssertEqual(env.rootState, .locked)
    }

    func testADelayTheBackendSaysShorterAndPastLocks() async {
        let app = await comeBack(.seconds(1), known: 60, away: .milliseconds(1100))
        await app.env.handleScenePhase(.active)
        await waitUntil { app.store.status == "locked" }
        XCTAssertFalse(app.env.pinGatePassed)
    }

    func testTheQuestionBesideTheReturnIsDroppedWhenTheAppGoesAwayAgain() async throws {
        let app = await comeBack(.silent, known: 60)
        let (env, transport) = (app.env, app.transport)
        await env.handleScenePhase(.active)
        await waitUntil { transport.calls("storage", "info").count == 1 }
        await env.handleScenePhase(.background)
        // frozen with the app, the backend never answered in the time a request is given
        transport.fail(try XCTUnwrap(transport.calls("storage", "info").first?.token), "timeout")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(transport.calls("storage", "lock").count, 0)
    }

    func testGoneAgainBeforeTheAnswerTheCountGoesOn() async throws {
        let app = await comeBack(.silent)
        let (env, transport) = (app.env, app.transport)
        let back = Task { await env.handleScenePhase(.active) }
        await waitUntil { transport.calls("storage", "info").count == 1 }
        await env.handleScenePhase(.background)
        let token = try XCTUnwrap(transport.calls("storage", "info").first?.token)
        transport.answer(token, ["slots": ["device"], "autolock": 1])
        await back.value
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertTrue(env.noticeTaps.isHeld, "still away")

        try await Task.sleep(for: .milliseconds(1100))
        await env.handleScenePhase(.active)
        XCTAssertEqual(app.store.status, "locked")
        XCTAssertFalse(env.pinGatePassed, "counted from the first time away")
    }

    func testATapThatBringsBackALockedAppWaitsForTheUnlock() async {
        let env = await comeBack(.refused).env
        env.noticeTaps.receive(thread: "me@example.org|ann@example.org")
        XCTAssertNil(env.noticeTaps.take(), "the tabs of before are still up")
        await env.handleScenePhase(.active)
        XCTAssertEqual(env.rootState, .locked)
        XCTAssertEqual(env.noticeTaps.thread, "me@example.org|ann@example.org", "kept for the tabs after the unlock")
        XCTAssertEqual(env.noticeTaps.take(), "me@example.org|ann@example.org")
    }

    /// the same phone: the close of the messages after 20 s away asked the store, whose answer came with the
    /// person back in front, and it went on to close them
    func testACloseAskedForWhileAwayIsDroppedOnceThePersonIsBack() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.handleScenePhase(.active)
        await env.handleScenePhase(.background)
        let answer = transport.onSend
        let held = HeldStatus()
        transport.onSend = { frame in
            if frame.module == "storage", frame.method == "status", held.frame == nil { held.frame = frame } else { answer?(frame) }
        }
        let closing = Task { await env.closeMainWhileAway() }
        await waitUntil { held.frame != nil }
        transport.onSend = answer
        await env.handleScenePhase(.active)
        if let frame = held.frame { answer?(frame) }
        await closing.value
        XCTAssertEqual(transport.calls("storage", "close_main").count, 0)
        XCTAssertEqual(store.status, "unlocked", "open under the person who is reading")
        XCTAssertTrue(env.pinGatePassed)
    }

    /// frozen with the request out, the app heard it run out of time, and the backend closed the messages all the same
    func testMessagesThatClosedThoughTheCloseFailedOpenAgainOnTheReturn() async {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        let before = env.rootState
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token, frame.module == "storage", frame.method == "close_main", !frame.args["cancel"].boolValue else {
                answer?(frame)
                return
            }
            if transport.calls("storage", "close_main").count > 1 { _ = store.reply(frame) }
            transport.fail(token, "timeout")
        }
        await env.closeMainWhileAway()
        XCTAssertEqual(store.status, "unlocked")
        await env.closeMainWhileAway()
        XCTAssertEqual(transport.calls("storage", "close_main").count, 2, "one that did not close is asked for again")
        XCTAssertEqual(store.status, "call")

        await env.reopenAfterAway()
        XCTAssertEqual(store.status, "unlocked")
        XCTAssertEqual(presence.prompts.count, 1, "no second sheet")
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(env.rootState, before)
    }

    /// the same with the store's answers in time and the wait at the last step before the request, a secret chat's end
    func testACloseStillEndingASecretChatWhenThePersonReturnsIsDropped() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.handleScenePhase(.active)
        await env.handleScenePhase(.background)
        let me = try BareJID("me@example.org")
        env.heldLiveSecrets = { [(me, "ann@example.org/phone")] }
        let answer = transport.onSend
        let held = HeldStatus()
        transport.onSend = { frame in
            if frame.module == "otr", frame.method == "end", held.frame == nil { held.frame = frame } else { answer?(frame) }
        }
        transport.clear()
        let closing = Task { await env.closeMainWhileAway() }
        await waitUntil { held.frame != nil }
        transport.onSend = answer
        env.heldLiveSecrets = { [] }
        await env.handleScenePhase(.active)
        if let frame = held.frame { answer?(frame) }
        await closing.value
        XCTAssertTrue(transport.calls("storage", "close_main").allSatisfy { $0.args["cancel"].boolValue }, "none but the return's own cancel")
        XCTAssertEqual(store.status, "unlocked")
        XCTAssertTrue(env.pinGatePassed)
    }
}

private final class HeldStatus: @unchecked Sendable {
    private let lock = NSLock()
    private var held: FakeTransport.SentFrame?

    var frame: FakeTransport.SentFrame? {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}
