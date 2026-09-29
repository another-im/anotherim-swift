import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// What the backend answers `storage status` with, changed by the test.
private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var status = "locked"

    var value: String {
        get { lock.withLock { status } }
        set { lock.withLock { status = newValue } }
    }
}

// The lock screen and the store's own state, kept apart (review 2026-09-29,
// H2): a VoIP wake opens the store with the device key alone so the call can
// ring, and that used to switch the root to the main screen -- anyone who
// could call the account removed the PIN gate for the next person to pick
// up the phone.
@MainActor
final class PinGateTests: XCTestCase {
    private func environment(_ status: StatusBox) -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": return .string(status.value)
            case "storage info": return .object(["slots": .array([.string("pin"), .string("device")])])
            case "account list": return .array([])
            default: return .null
            }
        }
        return (AppEnvironment.makeForTesting(transport: transport), transport)
    }

    func testAStoreABackgroundWakeOpenedLeavesTheAppBehindTheLockScreen() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)

        // The wake's unlock, as the backend reports it.
        status.value = "unlocked"
        transport.emit("storage", "Unlocked")
        await settle()
        XCTAssertEqual(env.rootState, .locked)

        // And whatever re-reads the state later keeps it there.
        await env.refreshAppState()
        XCTAssertEqual(env.rootState, .locked)
        XCTAssertFalse(env.pinGatePassed)
    }

    func testComingToTheFrontLocksAgainAStoreOnlyAWakeOpened() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        status.value = "unlocked"
        transport.emit("storage", "Unlocked")
        await settle()
        transport.clear()

        await env.handleScenePhase(.active)
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
        XCTAssertEqual(env.rootState, .locked)
    }

    // Review 2026-09-29, M3: a store no PIN opens (restored onto another
    // phone) had no way out; "Forgot PIN?" destroys it and starts over.
    func testForgettingThePinDestroysTheStoreAndStartsOverAtThePinSetup() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.module == "storage", frame.method == "destroy" {
                status.value = "plaintext"
                transport.answer(token, "")
            } else if frame.module == "storage", frame.method == "status" {
                transport.answer(token, .string(status.value))
            } else {
                transport.answer(token, .null)
            }
        }
        XCTAssertNil(await env.resetStore())
        XCTAssertEqual(transport.calls("storage", "destroy").count, 1)
        XCTAssertEqual(env.rootState, .setupPin)
    }
}
