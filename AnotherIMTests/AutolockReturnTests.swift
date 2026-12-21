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

    /// past the gate with the app open, then away and back with `delay` answered to the auto-lock's question
    private func comeBack(_ delay: Delay, away: Duration = .zero) async -> CameBack {
        let store = TieredStore(status: "locked", split: false)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.handleScenePhase(.active)
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(store.status, "unlocked")
        await env.handleScenePhase(.background)
        XCTAssertTrue(env.noticeTaps.isHeld, "a tap waits for the auto-lock's say")
        try? await Task.sleep(for: away)

        let answer = transport.onSend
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

    func testNoAnswerAboutTheAutolockLocks() async {
        let app = await comeBack(.refused)
        let env = app.env
        await env.handleScenePhase(.active)
        XCTAssertEqual(app.transport.calls("storage", "lock").count, 1)
        XCTAssertEqual(app.store.status, "locked")
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertEqual(env.rootState, .locked)
    }

    func testTheAutolockLocksAfterItsDelayAndNotBefore() async {
        let early = await comeBack(.seconds(60))
        await early.env.handleScenePhase(.active)
        XCTAssertTrue(early.env.pinGatePassed)
        XCTAssertEqual(early.store.status, "unlocked")
        XCTAssertFalse(early.env.noticeTaps.isHeld)

        let never = await comeBack(.seconds(0))
        await never.env.handleScenePhase(.active)
        XCTAssertTrue(never.env.pinGatePassed, "0 is off")
        XCTAssertEqual(never.store.status, "unlocked")

        let late = await comeBack(.seconds(1), away: .milliseconds(1100))
        await late.env.handleScenePhase(.active)
        XCTAssertFalse(late.env.pinGatePassed)
        XCTAssertEqual(late.store.status, "locked")
        XCTAssertEqual(late.env.rootState, .locked)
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
        let again = Task { await env.handleScenePhase(.active) }
        await waitUntil { transport.calls("storage", "info").count == 2 }
        transport.answer(try XCTUnwrap(transport.calls("storage", "info").last?.token), ["slots": ["device"], "autolock": 1])
        await waitUntil { app.store.status == "locked" }
        XCTAssertFalse(env.pinGatePassed, "counted from the first time away")
        again.cancel()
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
}
