import Foundation
import XCTest
@testable import AnotherIM

/// `XMPPRuntime` over `FakeTransport` (TACKY-MIGRATION.md §8.1): `login` is
/// `account add` + `account enable` + a wait for the first verdict, with the
/// account removed again on failure; `state(for:)` follows `conn State`.
final class XMPPRuntimeTests: XCTestCase {
    let jid = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    /// The arguments of a frame or event about the test's account.
    func accArgs(_ more: [String: JSONValue] = [:]) -> TackyArgs {
        var args: TackyArgs = ["acc": .string(jid.rawValue)]
        for (key, value) in more {
            args[key] = value
        }
        return args
    }

    /// The same, as the `args` of a sent frame reads.
    func accFrame(_ more: [String: JSONValue] = [:]) -> JSONValue {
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

        XCTAssertEqual(transport.sentMethods, ["account exists", "account add", "account enable"])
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
