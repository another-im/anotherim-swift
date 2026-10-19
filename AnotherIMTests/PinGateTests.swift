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

    // A locked store has no log, setting, account or conn module yet: a frame
    // for one of them was a backend bgerror and was lost (run-2.log, the
    // privacy settings and `conn resume` at launch). They wait for the store
    // to open, and go out once it does.
    func testNothingForTheStoresModulesGoesOutBeforeItOpens() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        await env.handleScenePhase(.active)
        XCTAssertEqual(transport.calls("setting", "set").count, 0)
        XCTAssertEqual(transport.calls("conn", "resume").count, 0)
        XCTAssertEqual(transport.calls("conn", "set_active").count, 0)
        XCTAssertEqual(transport.calls("log", "set_level").count, 0)

        status.value = "unlocked"
        await env.refreshAppState()
        XCTAssertEqual(Set(transport.calls("setting", "set").map { $0.args["key"].stringValue }),
                       ["send_chat_states", "send_chat_markers", "messages_from_strangers"])
        XCTAssertEqual(transport.calls("conn", "resume").count, 1)
        XCTAssertEqual(transport.calls("conn", "set_active").last?.args["active"], .number(1))
        XCTAssertEqual(transport.calls("log", "set_level").count, 1)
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
        let resetError = await env.resetStore()
        XCTAssertNil(resetError)
        XCTAssertEqual(transport.calls("storage", "destroy").count, 1)
        XCTAssertEqual(env.rootState, .setupPin)
    }
}
