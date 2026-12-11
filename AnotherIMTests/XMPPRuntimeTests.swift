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

    // MARK: - login

    func testLoginAddsEnablesAndResolvesOnConnected() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, 0) }

            case ("account", "enable"):
                transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "connecting"])
                transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "connected"])

            default:
                break
            }
        }

        try await runtime.login(jid, password: "secret", timeout: .seconds(5))

        // the sync store is read on its own once the account is ready, a frame that may or may not be out yet
        XCTAssertEqual(transport.sentMethods.filter { $0.hasPrefix("account ") }, ["account exists", "account add", "account enable"])
        let exists = try XCTUnwrap(transport.last("account", "exists"))
        XCTAssertNotNil(exists.token)
        XCTAssertEqual(exists.args, accFrame())
        let add = try XCTUnwrap(transport.last("account", "add"))
        XCTAssertNil(add.token)
        XCTAssertEqual(add.args, accFrame(["password": "secret"]))
        let enable = try XCTUnwrap(transport.last("account", "enable"))
        XCTAssertNil(enable.token)
        XCTAssertEqual(enable.args, accFrame())

        let state = await runtime.state(for: jid)
        XCTAssertEqual(state, .ready)
        let error = await runtime.lastConnectionError(for: jid)
        XCTAssertNil(error)
        let active = await runtime.activeAccounts()
        XCTAssertEqual(active, [jid])
    }

    func testLoginPassesTheWebSocketURLAlong() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, false) }

            case ("account", "enable"):
                transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "connected"])

            default:
                break
            }
        }
        try await runtime.login(jid, password: "secret", websocketURL: "wss://example.org/ws", timeout: .seconds(5))
        XCTAssertEqual(transport.last("account", "add")?.args, accFrame(["password": "secret", "websocket_url": "wss://example.org/ws"]))
    }

    func testLoginOnAuthErrorThrowsTheMessageAndRemovesTheAccount() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, 0) }

            case ("account", "enable"):
                transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "authenticating"])
                transport.emit("conn", "AuthError", ["acc": .string(account.rawValue), "message": "not-authorized"])

            default:
                break
            }
        }

        do {
            try await runtime.login(jid, password: "wrong", timeout: .seconds(5))
            XCTFail("the login should have thrown")
        } catch {
            XCTAssertEqual(error as? XMPPError, XMPPError(.authenticationFailed, "not-authorized"))
            XCTAssertEqual((error as? XMPPError)?.kind, .authenticationFailed)
            XCTAssertEqual((error as? XMPPError)?.message, "not-authorized")
            XCTAssertEqual((error as? XMPPError)?.retryable, false)
        }

        XCTAssertEqual(transport.sentMethods, ["account exists", "account add", "account enable", "account remove"])
        let remove = try XCTUnwrap(transport.last("account", "remove"))
        XCTAssertNil(remove.token)
        XCTAssertEqual(remove.args, accFrame())

        // The removal forgets what the session reported.
        let state = await runtime.state(for: jid)
        XCTAssertEqual(state, .stopped)
        let error = await runtime.lastConnectionError(for: jid)
        XCTAssertNil(error)
    }

    func testARefusedDowngradeIsNoBadPasswordAndSaysWhatHappened() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, 0) }

            case ("account", "enable"):
                transport.emit("conn", "AuthError", ["acc": .string(account.rawValue), "code": "DOWNGRADE_REFUSED", "message": "downgrade"])

            default:
                break
            }
        }
        do {
            try await runtime.login(jid, password: "right", timeout: .seconds(5))
            XCTFail("the login should have thrown")
        } catch {
            let refused = try XCTUnwrap(error as? XMPPError)
            XCTAssertEqual(refused.kind, .signInRefused)
            XCTAssertEqual(refused.message, AuthFailure(message: "downgrade", code: AuthFailure.downgradeRefused).text)
            let shown = await MainActor.run { SignInModel.message(for: refused) }
            XCTAssertNotEqual(shown, String(localized: .loginErrorInvalidCredentials))
        }
    }

    func testAnAuthErrorsCodeAndFlagsAreRead() {
        let failure = AuthFailure(["code": "CERT_PINNED_ONLY", "message": "m", "relink": false, "replaced": true])
        XCTAssertEqual(failure.code, AuthFailure.certPinnedOnly)
        XCTAssertTrue(failure.replaced)
        XCTAssertFalse(failure.isBadCredential)
        XCTAssertTrue(AuthFailure(["message": "not-authorized"]).isBadCredential)
        XCTAssertNil(AuthFailure(["message": "not-authorized"]).text)
        XCTAssertEqual(AuthFailure(["code": "POW_REJECTED", "message": "proof refused"]).text, "proof refused")
    }

    func testLoginOnAuthErrorWithoutAMessageSaysSignInFailed() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, 0) }

            case ("account", "enable"):
                transport.emit("conn", "AuthError", ["acc": .string(account.rawValue)])

            default:
                break
            }
        }
        do {
            try await runtime.login(jid, password: "wrong", timeout: .seconds(5))
            XCTFail("the login should have thrown")
        } catch {
            XCTAssertEqual(error as? XMPPError, XMPPError(.authenticationFailed, "Sign-in failed."))
        }
        XCTAssertEqual(transport.calls("account", "remove").count, 1)
    }

    func testLoginOnConnErrorThrowsConnectionFailed() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, 0) }

            case ("account", "enable"):
                transport.emit("conn", "ConnError", ["acc": .string(account.rawValue), "message": "connection refused"])

            default:
                break
            }
        }
        do {
            try await runtime.login(jid, password: "secret", timeout: .seconds(5))
            XCTFail("the login should have thrown")
        } catch {
            XCTAssertEqual(error as? XMPPError, XMPPError(.connectionFailed, "connection refused"))
            XCTAssertEqual((error as? XMPPError)?.retryable, true)
        }
        XCTAssertEqual(transport.calls("account", "remove").count, 1)
    }

    func testLoginRefusesAnAccountThatExistsBeforeSendingAnythingElse() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            frame.module == "account" && frame.method == "exists" ? 1 : nil
        }
        do {
            try await runtime.login(jid, password: "secret", timeout: .seconds(5))
            XCTFail("the login should have thrown")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .alreadyExists)
        }
        XCTAssertEqual(transport.sentMethods, ["account exists"])
    }

    // Review 2026-09-29, M2: a device link for an account already here used
    // to overwrite its token and, when the sign-in then failed, remove it.
    func testALinkForAnAccountAlreadyHereIsRefusedBeforeAnythingElseIsSent() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            frame.module == "account" && frame.method == "exists" ? 1 : nil
        }
        do {
            _ = try await runtime.loginFromUri("xmpp:Ann@example.org?login;token=t;ua=u;mech=m", timeout: .seconds(5))
            XCTFail("the link should have been refused")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .alreadyExists)
        }
        XCTAssertEqual(transport.sentMethods, ["account exists"])
        XCTAssertEqual(transport.last("account", "exists")?.args, accFrame())
    }

    func testAFailedLinkRemovesOnlyAnAccountItCreated() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "list"):
                // The link's account could not be read here, and it is there.
                if let token = frame.token { transport.answer(token, [.string(account.rawValue)]) }

            case ("account", "add_from_uri"):
                if let token = frame.token { transport.answer(token, .string(account.rawValue)) }

            case ("account", "enable"):
                transport.emit("conn", "AuthError", ["acc": .string(account.rawValue), "message": "token expired"])

            default:
                break
            }
        }
        do {
            _ = try await runtime.loginFromUri("xmpp:?login", timeout: .seconds(5))
            XCTFail("the sign-in should have failed")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .authenticationFailed)
        }
        XCTAssertEqual(transport.calls("account", "remove").count, 0)
    }

    func testTheAccountALinkNamesIsReadAsTheBackendReadsIt() {
        XCTAssertEqual(XMPPRuntime.accountInLoginUri("xmpp:ann%40example.org?login;token=x")?.rawValue, "ann@example.org")
        XCTAssertEqual(XMPPRuntime.accountInLoginUri(" xmpp://me@here/Ann@Example.org/res?login ")?.rawValue, "ann@example.org")
        XCTAssertNil(XMPPRuntime.accountInLoginUri("https://example.org"))
        XCTAssertNil(XMPPRuntime.accountInLoginUri("xmpp:?login"))
    }

    // libtacky's UriDecode no longer turns + into a space and refuses a
    // malformed % or bytes that are not UTF-8, which is what Foundation's
    // removingPercentEncoding does too: a link read here is one tacky reads.
    func testALinksAddressDecodesAsTackysUriDecodeDoes() {
        XCTAssertEqual(XMPPRuntime.accountInLoginUri("xmpp:ann+work%40example.org?login;token=a+b=c")?.rawValue, "ann+work@example.org")
        XCTAssertEqual(XMPPRuntime.accountInLoginUri("xmpp:%C3%A4nn@example.org?login")?.rawValue, "änn@example.org")
        for bad in ["%zz", "%", "%4", "%FF", "%C3"] {
            XCTAssertNil(XMPPRuntime.accountInLoginUri("xmpp:ann\(bad)@example.org?login"), bad)
        }
        XCTAssertEqual(DeviceLinkURI.classify("xmpp:ann@example.org?login;token=a+b%3D="), .login)
        XCTAssertEqual(DeviceLinkURI.classify("xmpp:reed@example.org?roster;preauth=a+b"), .invitation)
    }

    // Review 2026-09-29, L13: `account add` and `enable` are notifies, so a
    // refusal is an `error <MethodError>` -- which the wait used to sit out.
    func testLoginStopsAtOnceWhenTheBackendRefusesTheAccount() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, 0) }

            case ("account", "add"):
                transport.emit("error", "MethodError", [
                    "acc": .string(account.rawValue), "module": "account", "method": "add", "message": "Invalid JID"
                ])

            default:
                break
            }
        }
        let clock = ContinuousClock()
        let started = clock.now
        do {
            try await runtime.login(jid, password: "secret", timeout: .seconds(30))
            XCTFail("the login should have thrown")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .invalidArgument)
        }
        XCTAssertLessThan(clock.now - started, .seconds(5))
    }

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

    /// Asserts the intended verdict. As written, `waitForConnection` may
    /// report `.notRunning` here instead: cancelling the waiter ends its
    /// `for await` with `nil` (no `CancellationError` is thrown by an
    /// `AsyncStream`), so the loop falls through to `throw XMPPError.notRunning`.
    /// A `try Task.checkCancellation()` after the loop would fix the runtime.
    func testLoginTimesOutWhenTheSessionSaysNothing() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            frame.module == "account" && frame.method == "exists" ? 0 : nil
        }
        do {
            try await runtime.login(jid, password: "secret", timeout: .milliseconds(20))
            XCTFail("the login should have timed out")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .timeout)
            XCTAssertEqual((error as? XMPPError)?.message, "Connecting to example.org timed out.")
        }
        XCTAssertEqual(transport.sentMethods, ["account exists", "account add", "account enable", "account remove"])
    }
}

// MARK: - state(for:)

extension XMPPRuntimeTests {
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
        XCTAssertTrue(ready.isLive)

        transport.emit("conn", "State", accArgs(["state": "waiting", "retry_in": 5000, "attempt": 2]))
        await waitUntil { await runtime.state(for: account) == .reconnecting(attempt: 2, retryInMilliseconds: 5000) }
        let waiting = await runtime.state(for: jid)
        XCTAssertFalse(waiting.permitsOnlineActions)
        XCTAssertTrue(waiting.isLive)

        transport.emit("conn", "State", accArgs(["state": "suspended"]))
        await waitUntil { await runtime.state(for: account) == .suspended }

        transport.emit("conn", "State", accArgs(["state": "disconnected"]))
        await waitUntil { await runtime.state(for: account) == .stopped }
        let stopped = await runtime.state(for: jid)
        XCTAssertFalse(stopped.isLive)
    }

    func testStateIsFailedAfterAConnErrorUntilTheNextReady() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.emit("conn", "ConnError", accArgs(["message": "refused"]))
        transport.emit("conn", "State", accArgs(["state": "disconnected"]))
        await waitUntil { await runtime.state(for: account) == .failed(XMPPError(.connectionFailed, "refused")) }
        let lastError = await runtime.lastConnectionError(for: jid)
        XCTAssertEqual(lastError, XMPPError(.connectionFailed, "refused"))

        transport.emit("conn", "State", accArgs(["state": "connected"]))
        await waitUntil { await runtime.state(for: account) == .ready }
        let cleared = await runtime.lastConnectionError(for: jid)
        XCTAssertNil(cleared)
    }

    func testStateIsForgottenWhenTheAccountIsRemovedOrDisabled() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        transport.emit("conn", "State", accArgs(["state": "connected"]))
        await waitUntil { await runtime.state(for: account) == .ready }

        transport.emit("account", "Disabled", accArgs())
        await waitUntil { await runtime.state(for: account) == .stopped }
        let active = await runtime.activeAccounts()
        XCTAssertTrue(active.isEmpty)
    }

    // MARK: - Catch-ups

    // A chat opened mid-run never heard its start (ChatViewModel.learnCatchup).
    func testTheCatchupsRunningAreKnownToAChatOpenedMidRun() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        let room = "room@muc.example.org"
        let covers: @Sendable (String) async -> Bool = { chat in await runtime.isCatchingUp(account, chat: chat) }
        let none = await covers("bob@example.org")
        XCTAssertFalse(none)

        transport.emit("message", "CatchupStarted", accArgs(["jid": ""]))
        transport.emit("message", "CatchupStarted", accArgs(["jid": .string(room + "?join")]))
        await waitUntil { await covers("bob@example.org") }

        // The account's walk ends; the room's own goes on.
        transport.emit("message", "CatchupDone", accArgs(["jid": "", "count": 3]))
        await waitUntil { await !covers("bob@example.org") }
        let roomRunning = await covers(room + "?join")
        XCTAssertTrue(roomRunning)
        let sameRoom = await covers(room)
        XCTAssertTrue(sameRoom, "a room's chat with or without ?join")

        // A drop cuts a run off with no end said.
        transport.emit("conn", "State", accArgs(["state": "waiting", "retry_in": 5000, "attempt": 1]))
        await waitUntil { await !covers(room) }
    }

    func testARoomsCatchupClosesHoweverItsDoneSpellsTheRoom() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        let covers: @Sendable (String) async -> Bool = { chat in await runtime.isCatchingUp(account, chat: chat) }
        transport.emit("message", "CatchupStarted", accArgs(["jid": "Room@muc.example.org?join"]))
        await waitUntil { await covers("room@muc.example.org") }
        transport.emit("message", "CatchupDone", accArgs(["jid": "room@muc.example.org", "count": 1]))
        await waitUntil { await !covers("room@muc.example.org?join") }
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

    /// The line a request carried (RFC 6121 <status/>) is kept with it and
    /// goes when it is answered or withdrawn.
    func testARequestKeepsTheLineItCarried() async throws {
        let (runtime, transport) = try await makeRuntime()
        let account = jid
        let reed = try BareJID("reed@example.org")
        transport.emit("roster", "Subscribe", accArgs([
            "jid": "reed@example.org", "type": "subscribe", "nick": "", "status": " Hi, it is Reed ", "preauth": false
        ]))
        await waitUntil { await runtime.subscriptionRequestLine(reed, account: account) == "Hi, it is Reed" }
        transport.emit("roster", "Subscribe", accArgs([
            "jid": "reed@example.org", "type": "unsubscribe", "nick": "", "status": "", "preauth": false
        ]))
        await waitUntil { await runtime.subscriptionRequestLine(reed, account: account).isEmpty }
    }

    func testARequestsLineIsKeptAsOneBoundedLine() {
        XCTAssertEqual(XMPPRuntime.requestLine(" Hi,\n\n it is\tReed "), "Hi, it is Reed")
        XCTAssertEqual(XMPPRuntime.requestLine(String(repeating: "a", count: 500)).count, 200)
        XCTAssertEqual(XMPPRuntime.requestLine(" \n "), "")
    }

    /// A contact request and its answer are notice rows of the chat (libtacky
    /// 1.2.23), drawn as one line in libtacky's words.
    func testSubscriptionRowsAreNotices() {
        for type in ["subscription_request", "subscription_approved", "subscription_accepted", "omemo_session"] {
            let row = TackyMessage(["timestamp": 1, "content": ["type": .string(type), "body": "Added to contacts"]])
            XCTAssertTrue(row.isNotice, type)
        }
        XCTAssertFalse(TackyMessage(["timestamp": 1, "content": ["type": "text", "body": "hi"]]).isNotice)
        let request = TackyMessage(["timestamp": 1, "content": ["type": "subscription_request", "body": "Subscription request: hi"]])
        XCTAssertEqual(ChatNoticeItem(message: request).text, "Subscription request: hi")
    }

    // MARK: - Events

    func testEventsFoldFramesIntoXMPPEventsInOrder() async throws {
        let (runtime, transport) = try await makeRuntime()
        let stream = await runtime.events()
        transport.emit("conn", "State", accArgs(["state": "connected"]))
        // Another device's draft (libtacky 1.3: the sync store's `draft/<chat>`):
        // the store's change, then the row's draft and the composer's, in that order.
        transport.emit("sync", "Changed", accArgs([
            "ns": "shared", "key": "draft/reed@example.org", "value": #"{"text":"hi"}"#, "ts": 1_758_794_400_000_000, "remote": true
        ]))
        transport.emit("notify", "Settings", accArgs(["jid": "reed@example.org", "muted": "1", "mentions": 0, "until": "never"]))
        transport.emit("storage", "Locked", ["reason": "manual"])

        var seen: [XMPPEvent] = []
        for await event in stream {
            seen.append(event)
            if seen.count == 6 { break }
        }

        XCTAssertEqual(seen[0].account, jid)
        XCTAssertEqual(seen[0].kind, .connectionState(.ready))
        XCTAssertEqual(seen[1].kind, .syncChanged(key: "draft/reed@example.org", remote: true))
        XCTAssertEqual(seen[2].kind, .draftStored(jid: "reed@example.org", text: "hi", stamp: "1758794400000000"))
        XCTAssertEqual(seen[3].kind, .draft(jid: "reed@example.org", text: "hi", stamp: "1758794400000000"))
        XCTAssertEqual(seen[3].raw.name, "Changed")
        XCTAssertEqual(seen[4].kind, .notifySettings(jid: "reed@example.org", muted: true, mentions: false, until: "never"))
        XCTAssertNil(seen[5].account)
        XCTAssertEqual(seen[5].kind, .storageLocked(reason: "manual"))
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
        XCTAssertTrue(message.isEncrypted)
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

    /// Two starts at once (the app's bootstrap and a scene's) start one
    /// pump: each event reaches a subscriber once, in order.
    func testConcurrentStartsPumpEachEventOnce() async throws {
        let transport = FakeTransport()
        let runtime = XMPPRuntime(logger: AppLogger(), transport: transport)
        async let first: Void = runtime.start()
        async let second: Void = runtime.start()
        _ = try await (first, second)
        let started = await runtime.isStarted
        XCTAssertTrue(started)

        let stream = await runtime.events()
        for device in 1 ... 3 {
            transport.emit("omemo", "<IdentityReady>", accArgs(["device": .number(Double(device)), "fingerprint": "05ab12"]))
        }
        var seen: [XMPPEventKind] = []
        for await event in stream {
            seen.append(event.kind)
            if seen.count == 3 { break }
        }

        XCTAssertEqual(seen, (1 ... 3).map { .omemoIdentityReady(device: $0, fingerprint: "05ab12") })
    }

    func testStopEndsTheEventStreams() async throws {
        let (runtime, _) = try await makeRuntime()
        let stream = await runtime.events()
        await runtime.stop()
        var ended = true
        for await _ in stream {
            ended = false
        }
        XCTAssertTrue(ended)
        let started = await runtime.isStarted
        XCTAssertFalse(started)
    }
}
