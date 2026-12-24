import Foundation
import XCTest
@testable import AnotherIM

/// How long a background wake for a push that names no chat stays up.
@MainActor
final class PushWakeTests: XCTestCase {
    private func settle(limit: Duration = .seconds(5), isWanted: @MainActor () -> Bool = { true }, isSettled: @MainActor () async -> Bool) async -> Bool {
        await PushWake.settle(limit: limit, quiet: .milliseconds(30), step: .milliseconds(5), isWanted: isWanted, isSettled: isSettled)
    }

    func testItWaitsUntilTheAccountIsQuietForAWhile() async {
        // connected, then a catch-up starts, then it is over
        var asked = 0
        let settled = await settle {
            asked += 1
            return asked == 1 || asked > 4
        }
        XCTAssertTrue(settled)
        XCTAssertGreaterThan(asked, 5, "the first quiet moment is not enough")
    }

    func testItGivesUpWhenTheTimeRunsOut() async {
        let settled = await settle(limit: .milliseconds(40)) { false }
        XCTAssertFalse(settled)
    }

    func testItEndsWhenTheAppComesToTheFront() async {
        var asked = 0
        let settled = await settle(isWanted: { asked < 3 }, isSettled: {
            asked += 1
            return false
        })
        XCTAssertFalse(settled)
        XCTAssertEqual(asked, 3)
    }
}

/// a whole wake over the fake backend, the app away
extension TieredPinGateTests {
    private nonisolated static let waker = "me@example.org"
    private static let left = Date(timeIntervalSince1970: 1_700_000_000)

    private struct Woken {
        let env: AppEnvironment
        let transport: FakeTransport
        let store: TieredStore
    }

    /// an app that ios started in the background for the push: the store locked, one account, stamped when the person left
    private func wokenApp() async throws -> Woken {
        let store = TieredStore(status: "locked", split: true)
        let (env, transport) = environment(store, FakePresence())
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "account list": transport.answer(token, [.string(Self.waker)])
            case "account get": transport.answer(token, ["jid": .string(Self.waker), "enabled": true])
            default: answer?(frame)
            }
        }
        await env.bootstrap()
        await IdleReport.shared.wentAway(at: Self.left, accounts: [Self.waker], inCall: false, api: try env.api())
        addTeardownBlock { await IdleReport.shared.forget() }
        transport.clear()
        return Woken(env: env, transport: transport, store: store)
    }

    private func connect(_ transport: FakeTransport) {
        transport.emit("conn", "State", ["acc": .string(Self.waker), "state": "connected"])
    }

    func testAWakeLeavesTheLastActiveStampAsThePersonLeftIt() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let wake = Task { await env.handleSenderlessPush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        let order = transport.sentMethods
        let resumed = try XCTUnwrap(order.firstIndex(of: "conn resume"))
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "presence set_idle")), resumed)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "conn set_active")), resumed)

        connect(transport)
        let settled = await wake.value
        XCTAssertTrue(settled)
        XCTAssertEqual(transport.calls("presence", "set_idle").map(\.args), [["acc": .string(Self.waker), "since": .number(Double(IdleReport.microseconds(Self.left)))]])
        XCTAssertEqual(transport.calls("conn", "set_active").map(\.args), [["active": .number(0)]])
        XCTAssertEqual(IdleReport.shared.stamps, [Self.waker: IdleReport.microseconds(Self.left)], "cleared when the person is back")
        XCTAssertEqual(app.store.status, "locked")
    }
}
