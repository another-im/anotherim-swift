import AnotherFormat
import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// `OnboardingClient.live`: the accounts, signing in by password, OAuth or
/// link and following the connection, removing, and the registration
/// session's frames, events and form.
@MainActor
final class OnboardingLiveTests: XCTestCase {
    private let ada = "ada@example.net"

    private func expectError<T>(_ work: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async -> XMPPError? {
        do {
            _ = try await work()
            XCTFail("expected an error", file: file, line: line)
            return nil
        } catch {
            return error as? XMPPError
        }
    }

    func testTheAccountsAreOfflineOrDisabled() async throws {
        let (env, _, answers) = try await liveEnvironment(accounts: ["me@example.org", "work@example.com"])
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(frame.args["acc"].stringValue == "me@example.org")])
        }
        let client = OnboardingClient.live(env)

        let accounts = try await client.accounts()
        XCTAssertEqual(accounts, [
            Account(jid: "me@example.org", name: "me", connection: .offline),
            Account(jid: "work@example.com", name: "work", connection: .disabled)
        ])

        answers.refuse("account list", "locked")
        let error = await expectError { try await client.accounts() }
        XCTAssertEqual(error, XMPPError(.backend, "locked"))
    }

    func testAnAccountIsEnabledByItsAddress() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = OnboardingClient.live(env)
        try await client.enable(ada)
        XCTAssertEqual(transport.args("account", "enable")["acc"].stringValue, ada)

        let error = await expectError { try await client.enable("not an address") }
        XCTAssertEqual(error?.kind, .invalidArgument)
    }

    func testASignInAddsEnablesAndFollowsTheConnection() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let server = ServerChoice(domain: "example.net", host: "xmpp.example.net", port: 5223, directTLS: true)
        let progress = Collected(OnboardingClient.live(env).signIn(ada, "secret", server))
        defer { progress.stop() }
        await waitUntil { transport.sentMethods.contains("account enable") }

        let add = transport.args("account", "add")
        XCTAssertEqual(add["acc"].stringValue, ada)
        XCTAssertEqual(add["password"].stringValue, "secret")
        XCTAssertEqual(add["host"].stringValue, "xmpp.example.net")
        XCTAssertEqual(add["port"].intValue, 5223)
        XCTAssertEqual(add["tls"].stringValue, "direct")
        XCTAssertEqual(add["websocket_url"], .null)

        transport.emit("conn", "State", acc: "me@example.org", ["state": "connected"])
        transport.emit("conn", "State", acc: ada, ["state": "connecting"])
        transport.emit("conn", "State", acc: ada, ["state": "waiting"])
        transport.emit("conn", "Features", acc: ada)
        transport.emit("conn", "State", acc: ada, ["state": "connected"])
        await waitUntil { await progress.values.count >= 3 }
        XCTAssertEqual(progress.values, [.state("connecting"), .state("waiting"), .connected], "another account's state is not ours")
    }

    func testASignInOverAWebSocketThatTheServerRefuses() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = OnboardingClient.live(env)
        let server = ServerChoice(domain: "example.net", websocketURL: "wss://example.net/ws")
        let refused = Collected(client.signIn(ada, "wrong", server))
        defer { refused.stop() }
        await waitUntil { transport.sentMethods.contains("account enable") }
        let add = transport.args("account", "add")
        XCTAssertEqual(add["websocket_url"].stringValue, "wss://example.net/ws")
        XCTAssertEqual(add["host"], .null)
        XCTAssertEqual(add["tls"], .null)

        transport.emit("conn", "AuthError", acc: ada, ["message": "not-authorized"])
        await waitUntil { await refused.values == [.authFailed] }

        let unreachable = Collected(client.watch(ada))
        defer { unreachable.stop() }
        await settle()
        transport.emit("conn", "ConnError", acc: ada, ["message": "no route"])
        await waitUntil { await unreachable.values == [.connectionFailed] }

        let silent = Collected(client.watch(ada))
        defer { silent.stop() }
        await settle()
        transport.emit("conn", "ConnError", acc: ada, ["message": "STARTTLS: no <proceed/> within 10s"])
        await waitUntil { await silent.values == [.notResponding] }
    }

    func testWatchingAnAccountAlreadyConnectedEndsAtOnce() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let runtime = try env.xmppRuntime()
        let bare = try BareJID(ada)
        transport.emit("conn", "State", acc: ada, ["state": "connected"])
        await waitUntil { await runtime.state(for: bare) == .ready }

        let watched = Collected(OnboardingClient.live(env).watch(ada))
        defer { watched.stop() }
        await waitUntil { await watched.values == [.connected] }
        XCTAssertFalse(transport.sentMethods.contains("account add"), "a watch sends nothing")
    }

    func testRemovingForgetsAKnownAccountOrAsksTheBackend() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = OnboardingClient.live(env)

        await client.remove("Me@example.org")
        XCTAssertEqual(transport.args("account", "remove")["acc"].stringValue, "me@example.org", "known here: removed locally")
        await client.remove(ada)
        XCTAssertEqual(transport.args("account", "remove")["acc"].stringValue, ada, "unknown here: the backend's")
        XCTAssertEqual(transport.calls("account", "remove").count, 2)

        await client.finish("me@example.org")
        await client.finish("not an address")
    }

    func testOAuthAndALinkSignIn() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = OnboardingClient.live(env)

        answers["account oauth_begin"] = ["url": "https://auth.example.net/authorize?x=1"]
        let page = try await client.oauthBegin(ada, "anotherim://oauth")
        XCTAssertEqual(page.absoluteString, "https://auth.example.net/authorize?x=1")
        answers["account oauth_finish"] = .string(ada)
        let jid = try await client.oauthFinish(ada, try XCTUnwrap(URL(string: "anotherim://oauth?code=abc")))
        XCTAssertEqual(jid, ada)
        XCTAssertEqual(transport.args("account", "oauth_finish")["url"].stringValue, "anotherim://oauth?code=abc")

        answers["account add_from_uri"] = .string(ada)
        let linked = try await client.signInWithLink("xmpp:ada@example.net?login;token=t")
        XCTAssertEqual(linked, ada)
        XCTAssertEqual(transport.args("account", "enable")["acc"].stringValue, ada, "and enabled")

        answers.refuse("account oauth_begin", "no-oauth")
        let noOAuth = await expectError { try await client.oauthBegin(ada, "anotherim://oauth") }
        XCTAssertEqual(noOAuth, XMPPError(.backend, "no-oauth"))
        answers.refuse("account oauth_finish", "denied")
        let denied = await expectError { try await client.oauthFinish(ada, try XCTUnwrap(URL(string: "anotherim://oauth"))) }
        XCTAssertEqual(denied, XMPPError(.backend, "denied"))
        answers.refuse("account add_from_uri", "bad link")
        let bad = await expectError { try await client.signInWithLink("xmpp:nobody") }
        XCTAssertEqual(bad, XMPPError(.backend, "bad link"))
    }

    func testTheRegistrationsFrames() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = OnboardingClient.live(env)

        await client.registerStart("t1", ServerChoice(domain: "example.net"))
        XCTAssertEqual(transport.args("register", "connect")["host"].stringValue, "example.net")
        XCTAssertEqual(transport.args("register", "connect")["token"].stringValue, "t1")
        XCTAssertEqual(transport.args("register", "connect")["url"], .null)
        await client.registerStart("t1", ServerChoice(domain: "example.net", websocketURL: "wss://example.net/ws"))
        XCTAssertEqual(transport.args("register", "connect")["url"].stringValue, "wss://example.net/ws")

        await client.registerChallenge("t1", "pow")
        XCTAssertEqual(transport.args("register", "set_challenge")["challenge"].stringValue, "pow")
        await client.registerCancel("t1")
        XCTAssertEqual(transport.args("register", "cancel")["token"].stringValue, "t1")

        answers["register media"] = .string(Data([1, 2, 3]).base64EncodedString())
        let picture = try await client.registerMedia("t1", "ocr")
        XCTAssertEqual(picture, Data([1, 2, 3]))
        XCTAssertEqual(transport.args("register", "media")["var"].stringValue, "ocr")
        XCTAssertTrue(client.version().hasPrefix("another.im "))
    }

    func testTheFormIsReadAndItsAnswersGoAsItsFieldsTake() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = OnboardingClient.live(env)
        answers["register form"] = [
            "title": "Sign up", "instructions": "Pick a name",
            "fields": [
                ["var": "username", "type": "text-single", "label": "Name", "required": true],
                ["var": "topics", "type": "list-multi", "desc": "Any", "value": ["a"], "options": [["label": "A", "value": "a"], ["label": "B", "value": "b"]]],
                ["var": "username", "type": "text-private"]
            ]
        ]

        let form = try await client.registerForm("t1")
        XCTAssertEqual(form.title, "Sign up")
        XCTAssertEqual(form.instructions, "Pick a name")
        XCTAssertEqual(form.fields.first, FormField(variable: "username", kind: .text, label: "Name", required: true))
        XCTAssertEqual(form.fields[1], FormField(
            variable: "topics", kind: .listMulti, description: "Any", values: ["a"], options: [.init(label: "A", value: "a"), .init(label: "B", value: "b")]
        ))

        await client.registerSubmit("t1", ["username": ["ada", "ignored"], "topics": ["a", "b"], "extra": []])
        XCTAssertEqual(transport.args("register", "submit")["values"], [
            "username": "ada", "topics": ["a", "b"], "extra": ""
        ], "a list for a multi field, the first answer otherwise; the first field of a name wins")
        await client.registerSubmit("t2", ["topics": ["a", "b"]])
        XCTAssertEqual(transport.args("register", "submit")["values"], ["topics": "a"], "a form never fetched: single answers")

        answers.refuse("register form", "gone")
        do {
            _ = try await client.registerForm("t1")
            XCTFail("a refused form throws")
        } catch {}
    }

    func testTheRegistrationEventsOfItsToken() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let events = Collected(OnboardingClient.live(env).registerEvents("t1"))
        defer { events.stop() }
        await settle()

        transport.emit("register", "Form", ["token": "t2", "challenges": ["pow"]])
        transport.emit("register", "Form", ["token": "t1", "challenges": "captcha pow", "challenge": "captcha"])
        transport.emit("register", "MediaReady", ["token": "t1", "var": "ocr"])
        transport.emit("register", "Error", ["token": "t1", "message": "conflict"])
        transport.emit("conn", "State", acc: ada, ["state": "connected"])
        transport.emit("register", "Success", ["token": "t1"])
        await waitUntil { await events.values.count >= 4 }
        XCTAssertEqual(events.values, [
            .form(challenges: ["captcha", "pow"], challenge: "captcha"), .media(variable: "ocr"), .failure("conflict"), .success
        ], "another token's and other modules' events are not its")
    }
}
