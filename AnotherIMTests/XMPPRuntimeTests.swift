import Foundation
import XCTest
@testable import AnotherIM

/// `XMPPRuntime` over `FakeTransport` (TACKY-MIGRATION.md §8.1): `login` is
/// `account add` + `account enable` + a wait for the first verdict, with the
/// account removed again on failure; `state(for:)` follows `conn State`.
final class XMPPRuntimeTests: XCTestCase {
    private let jid = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    /// The arguments of a frame or event about the test's account.
    private func accArgs(_ more: [String: JSONValue] = [:]) -> TackyArgs {
        var args: TackyArgs = ["acc": .string(jid.rawValue)]
        for (key, value) in more {
            args[key] = value
        }
        return args
    }

    /// The same, as the `args` of a sent frame reads.
    private func accFrame(_ more: [String: JSONValue] = [:]) -> JSONValue {
        .object(accArgs(more))
    }

    // MARK: - The backend

    // Review 2026-09-29, L13: after `backend Dead`, Retry asked the dead
    // backend again, since `start` does nothing once started.
    func testRestartingTheBackendAfterItDiedAnswersAgainUnderTheSameSubscribers() async throws {
        let (runtime, transport) = try await makeRuntime()
        let stream = await runtime.events()
        transport.emit("backend", "Dead", ["error": "init failed"])
        await waitUntil { await runtime.isBackendRunning == false }

        try await runtime.restartBackend()
        let running = await runtime.isBackendRunning
        XCTAssertTrue(running)
        transport.answerRequests { frame in
            frame.module == "account" && frame.method == "list" ? .array([]) : nil
        }
        let accounts = try await runtime.api.accountList()
        XCTAssertEqual(accounts, [])

        // The screens' stream is the same one, and still hears the new backend.
        transport.emit("conn", "State", accArgs(["state": "connected"]))
        var heard = false
        for await event in stream where event.account == jid {
            heard = true
            break
        }
        XCTAssertTrue(heard)
    }

    func testRestartingABackendNeverStartedStartsIt() async throws {
        let runtime = XMPPRuntime(logger: AppLogger(), transport: FakeTransport())
        let before = await runtime.isStarted
        XCTAssertFalse(before)
        try await runtime.restartBackend()
        let after = await runtime.isStarted
        XCTAssertTrue(after)
    }

    // MARK: - state(for:)

    func testStateFollowsConnStateEvents() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        let unknown = await runtime.state(for: jid)
        XCTAssertEqual(unknown, .stopped)

        transport.emit("conn", "State", accArgs(["state": "connecting"]))
        await waitUntil { await runtime.state(for: account) == .connecting }

        transport.emit("conn", "State", accArgs(["state": "authenticating"]))
        await waitUntil { await runtime.state(for: account) == .authenticating }

        transport.emit("conn", "State", accArgs(["state": "binding"]))
        await waitUntil { await runtime.state(for: account) == .synchronizing }

        transport.emit("conn", "State", accArgs(["state": "connected"]))
        await waitUntil { await runtime.state(for: account) == .ready }
        let ready = await runtime.state(for: jid)
        XCTAssertTrue(ready.permitsOnlineActions)

        transport.emit("conn", "State", accArgs(["state": "waiting", "retry_in": 5000, "attempt": 2]))
        await waitUntil { await runtime.state(for: account) == .reconnecting(attempt: 2, retryInMilliseconds: 5000) }
        let waiting = await runtime.state(for: jid)
        XCTAssertFalse(waiting.permitsOnlineActions)

        transport.emit("conn", "State", accArgs(["state": "suspended"]))
        await waitUntil { await runtime.state(for: account) == .suspended }

        transport.emit("conn", "State", accArgs(["state": "disconnected"]))
        await waitUntil { await runtime.state(for: account) == .stopped }
    }

    func testStateIsFailedAfterAConnErrorUntilTheNextReady() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.emit("conn", "ConnError", accArgs(["message": "refused"]))
        transport.emit("conn", "State", accArgs(["state": "disconnected"]))
        await waitUntil { await runtime.state(for: account) == .failed(XMPPError(.connectionFailed, "refused")) }

        transport.emit("conn", "State", accArgs(["state": "connected"]))
        await waitUntil { await runtime.state(for: account) == .ready }
    }

    func testStateIsForgottenWhenTheAccountIsRemovedOrDisabled() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.emit("conn", "State", accArgs(["state": "connected"]))
        await waitUntil { await runtime.state(for: account) == .ready }

        transport.emit("account", "Disabled", accArgs())
        await waitUntil { await runtime.state(for: account) == .stopped }
    }

    // MARK: - Subscription requests

    /// BUG_84: the requests said at login, before any screen listens, are
    /// still there for a screen opened later.
    func testSubscriptionRequestsAreKeptUntilAnsweredWithdrawnOrDestroyed() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        let reed = try BareJID("reed@example.org")
        let lee = try BareJID("lee@example.org")
        let preapproved = try BareJID("pre@example.org")
        func subscribe(_ from: BareJID, _ type: String, nick: String = "", preauth: Bool = false) {
            transport.emit("roster", "Subscribe", accArgs([
                "jid": .string(from.rawValue), "type": .string(type), "nick": .string(nick), "status": "", "preauth": .bool(preauth)
            ]))
        }

        subscribe(reed, "subscribe", nick: " Reed ")
        subscribe(lee, "subscribe")
        subscribe(account, "subscribe")
        subscribe(preapproved, "subscribe", preauth: true)
        await waitUntil { await runtime.subscriptionRequests(for: account).count == 2 }
        await settle()
        let open = await runtime.subscriptionRequests(for: account)
        XCTAssertEqual(open, [reed: "Reed", lee: ""])

        subscribe(lee, "unsubscribe")
        await waitUntil { await runtime.subscriptionRequests(for: account) == [reed: "Reed"] }
        await runtime.forgetSubscriptionRequest(reed, account: account)
        let answered = await runtime.subscriptionRequests(for: account)
        XCTAssertTrue(answered.isEmpty)

        subscribe(reed, "subscribe")
        await waitUntil { await runtime.subscriptionRequests(for: account).count == 1 }
        transport.emit("storage", "Locked", ["reason": "manual"])
        await settle()
        let locked = await runtime.subscriptionRequests(for: account)
        XCTAssertEqual(locked, [reed: ""])
        transport.emit("storage", "Destroyed", [:])
        await waitUntil { await runtime.subscriptionRequests(for: account).isEmpty }
    }

    // MARK: - Events

    func testEventsFoldFramesIntoXMPPEventsInOrder() async throws {
        let (runtime, transport) = try await makeRuntime()
        let stream = await runtime.events()
        transport.emit("conn", "State", accArgs(["state": "connected"]))
        transport.emit("chats", "<Draft>", accArgs(["jid": "reed@example.org", "text": "hi", "ts": "2026-09-25T10:00:00Z"]))
        transport.emit("notify", "Settings", accArgs(["jid": "reed@example.org", "muted": "1", "mentions": 0, "until": "never"]))
        transport.emit("storage", "Locked", ["reason": "manual"])

        var seen: [XMPPEvent] = []
        for await event in stream {
            seen.append(event)
            if seen.count == 4 { break }
        }

        XCTAssertEqual(seen[0].account, jid)
        XCTAssertEqual(seen[0].kind, .connectionState(.ready))
        XCTAssertEqual(seen[1].kind, .draft(jid: "reed@example.org", text: "hi", stamp: "2026-09-25T10:00:00Z"))
        XCTAssertEqual(seen[1].raw.name, "Draft")
        XCTAssertEqual(seen[2].kind, .notifySettings(jid: "reed@example.org", muted: true, mentions: false, until: "never"))
        XCTAssertNil(seen[3].account)
        XCTAssertEqual(seen[3].kind, .storageLocked(reason: "manual"))
    }

    func testADecryptFailureIsShownByTheRowWhoseBodyIsItsPlaceholder() async throws {
        let (runtime, transport) = try await makeRuntime()
        let stream = await runtime.events()
        let placeholder = "This message was not encrypted for this device."
        transport.emit("omemo", "DecryptFailed", accArgs([
            "jid": "reed@example.org", "device": 4242, "reason": "not_for_us", "text": .string(placeholder)
        ]))
        transport.emit("message", "New", accArgs([
            "jid": "reed@example.org",
            "message": ["timestamp": 1_695_600_000_123_456, "encryption": "omemo", "content": ["type": "text", "body": .string(placeholder)]]
        ]))

        var seen: [XMPPEvent] = []
        for await event in stream {
            seen.append(event)
            if seen.count == 2 { break }
        }

        // The reason is a code word now; the event itself changes nothing.
        XCTAssertEqual(seen[0].kind, .omemoDecryptFailed(jid: "reed@example.org", device: 4242))
        guard case .messageNew(let chat, let message) = seen[1].kind else {
            return XCTFail("the row should arrive as message New, not \(seen[1].kind)")
        }
        XCTAssertEqual(chat, "reed@example.org")
        XCTAssertEqual(message.body, placeholder)
    }

    func testANewOMEMOIdentityIsAnnouncedWithItsDeviceAndFingerprint() async throws {
        let (runtime, transport) = try await makeRuntime()
        let stream = await runtime.events()
        transport.emit("omemo", "<IdentityReady>", accArgs(["device": 1_234_567, "fingerprint": "05ab12"]))

        var seen: [XMPPEvent] = []
        for await event in stream {
            seen.append(event)
            if seen.count == 1 { break }
        }

        XCTAssertEqual(seen[0].account, jid)
        XCTAssertEqual(seen[0].kind, .omemoIdentityReady(device: 1_234_567, fingerprint: "05ab12"))
    }
}
