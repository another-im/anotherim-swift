import Foundation
import XCTest
@testable import AnotherIM

/// `TackyBackend` over `FakeTransport`: the twin of anotherim-web's
/// `test/backend.test.ts`. A request is `["module","method",{args},token]`
/// answered by `["result",token,data]` or refused by `["error",token,"msg"]`;
/// a notify has no token and is never awaited; events fan out in the order
/// the backend emitted them, with the bracketed names bared.
final class TackyBackendTests: XCTestCase {
    // MARK: - Requests

    func testRequestSendsTheFrameWithAnIntegerTokenAndResolvesOnItsResult() async throws {
        let (backend, transport) = try await makeBackend()
        let task = Task { try await backend.request("account", "list") }
        await waitUntil { transport.sent.count == 1 }

        let frame = try XCTUnwrap(transport.sent.first)
        XCTAssertEqual(frame.module, "account")
        XCTAssertEqual(frame.method, "list")
        XCTAssertEqual(frame.args, [:])
        XCTAssertEqual(frame.token?.int, 1)
        XCTAssertEqual(frame.raw, #"["account","list",{},1]"#)

        let token = try XCTUnwrap(frame.token)
        transport.answer(token, ["a@b"])
        let reply = try await task.value
        XCTAssertEqual(reply, ["a@b"])
    }

    func testRequestCarriesItsArguments() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "ok" }
        let reply = try await backend.request("account", "get", ["acc": "a@b", "enabled": 1])
        XCTAssertEqual(reply, "ok")
        XCTAssertEqual(transport.last("account", "get")?.raw, #"["account","get",{"acc":"a@b","enabled":1},1]"#)
    }

    func testEveryRequestGetsADistinctTokenAndRepliesRouteByIt() async throws {
        let (backend, transport) = try await makeBackend()
        let first = Task { try await backend.request("a", "x") }
        await waitUntil { transport.sent.count == 1 }
        let second = Task { try await backend.request("b", "y") }
        await waitUntil { transport.sent.count == 2 }

        let tokens = transport.sent.compactMap { $0.token?.int }
        XCTAssertEqual(tokens, [1, 2])

        // Out of order: the second reply first.
        transport.answer(2, "second")
        transport.answer(1, "first")
        let firstReply = try await first.value
        let secondReply = try await second.value
        XCTAssertEqual(firstReply, "first")
        XCTAssertEqual(secondReply, "second")
    }

    func testAnErrorFrameThrowsTheBackendsWords() async throws {
        let (backend, transport) = try await makeBackend()
        let task = Task { try await backend.request("muc", "join") }
        await waitUntil { transport.sent.count == 1 }
        let token = try XCTUnwrap(transport.sent.first?.token)
        transport.fail(token, "not implemented")

        do {
            _ = try await task.value
            XCTFail("the request should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("not implemented"))
            XCTAssertEqual((error as? TackyError)?.backendMessage, "not implemented")
        }
    }

    func testAResultForAnUnknownTokenIsDropped() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answer(99, "stray")
        transport.answerRequests { _ in "mine" }
        let reply = try await backend.request("a", "x")
        XCTAssertEqual(reply, "mine")
    }

    func testRequestBeforeStartThrowsNotRunning() async {
        let backend = TackyBackend(transport: FakeTransport(), logger: AppLogger())
        do {
            _ = try await backend.request("a", "x")
            XCTFail("the request should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .notRunning)
        }
    }

    // MARK: - Notifies

    func testNotifySendsThreeElementsAndAwaitsNothing() async throws {
        let (backend, transport) = try await makeBackend()
        await backend.notify("account", "enable", ["acc": "a@b"])

        let frame = try XCTUnwrap(transport.sent.first)
        XCTAssertNil(frame.token)
        XCTAssertEqual(frame.raw, #"["account","enable",{"acc":"a@b"}]"#)
        XCTAssertEqual(try JSONValue.parse(frame.raw).arrayValue.count, 3)

        // A notify never takes a token, so the next request still gets 1.
        transport.answerRequests { _ in .null }
        _ = try await backend.request("a", "x")
        XCTAssertEqual(transport.last("a", "x")?.token?.int, 1)
    }

    // MARK: - Events

    func testEventsReachSubscribersInOrderWithBracketsStripped() async throws {
        let (backend, transport) = try await makeBackend()
        let stream = await backend.events()

        transport.emit("conn", "State", ["acc": "a@b", "state": "connected"])
        transport.emit("message", "<OwnRead>", ["acc": "a@b", "jid": "reed@x", "timestamp": 5])
        transport.emit("chats", "<Draft>", ["acc": "a@b", "jid": "reed@x", "text": "hi", "ts": "2026-09-25T10:00:00Z"])

        var seen: [TackyEvent] = []
        for await event in stream {
            seen.append(event)
            if seen.count == 3 { break }
        }

        XCTAssertEqual(seen.map(\.module), ["conn", "message", "chats"])
        XCTAssertEqual(seen.map(\.name), ["State", "OwnRead", "Draft"])
        XCTAssertEqual(seen[0], TackyEvent(module: "conn", name: "State", args: ["acc": "a@b", "state": "connected"]))
        XCTAssertEqual(seen[0].acc, "a@b")
        XCTAssertEqual(seen[1].jid, "reed@x")
        XCTAssertEqual(seen[1].args["timestamp"].int64, 5)
        XCTAssertTrue(seen[1].matches("message", "OwnRead"))
        XCTAssertFalse(seen[1].matches("message", "<OwnRead>"))
        XCTAssertEqual(seen[2].args["text"].stringValue, "hi")
    }

    func testEveryEventReachesEverySubscriber() async throws {
        let (backend, transport) = try await makeBackend()
        let one = await backend.events()
        let two = await backend.events()
        transport.emit("conn", "State", ["state": "connecting"])

        var fromOne: TackyEvent?
        for await event in one {
            fromOne = event
            break
        }
        var fromTwo: TackyEvent?
        for await event in two {
            fromTwo = event
            break
        }
        XCTAssertEqual(fromOne?.name, "State")
        XCTAssertEqual(fromTwo?.name, "State")
    }

    func testAnEventWithoutArgumentsReadsAsAnEmptyObject() async throws {
        let (backend, transport) = try await makeBackend()
        let stream = await backend.events()
        transport.deliver(#"["event","storage","Unlocked"]"#)
        var seen: TackyEvent?
        for await event in stream {
            seen = event
            break
        }
        XCTAssertEqual(seen?.name, "Unlocked")
        XCTAssertEqual(seen?.args, .object([:]))
        XCTAssertNil(seen?.acc)
    }

    func testAnUnparsableFrameIsIgnored() async throws {
        let (backend, transport) = try await makeBackend()
        let stream = await backend.events()
        transport.deliver("not json")
        transport.deliver(#"{"a":1}"#)
        transport.deliver(#"["hello",1,2]"#)
        transport.emit("conn", "State", ["state": "connected"])
        var seen: TackyEvent?
        for await event in stream {
            seen = event
            break
        }
        XCTAssertEqual(seen?.name, "State")
    }

    // MARK: - Death, timeouts and stopping

    func testBackendDeadFailsAPendingRequestAndEveryOneAfterIt() async throws {
        let (backend, transport) = try await makeBackend()
        let task = Task { try await backend.request("account", "list") }
        await waitUntil { transport.sent.count == 1 }
        transport.emit("backend", "Dead", ["error": "segfault"])

        do {
            _ = try await task.value
            XCTFail("the request should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .dead("segfault"))
        }

        let running = await backend.isRunning
        XCTAssertFalse(running)
        do {
            _ = try await backend.request("account", "list")
            XCTFail("a request after death should throw at once")
        } catch {
            XCTAssertEqual(error as? TackyError, .dead("segfault"))
        }
        XCTAssertEqual(transport.sent.count, 1)
    }

    func testBackendDeadStillReachesSubscribers() async throws {
        let (backend, transport) = try await makeBackend()
        let stream = await backend.events()
        transport.emit("backend", "Dead", [:])
        var seen: TackyEvent?
        for await event in stream {
            seen = event
            break
        }
        XCTAssertEqual(seen?.module, "backend")
        XCTAssertEqual(seen?.name, "Dead")
    }

    func testAnUnansweredRequestTimesOutNamingTheFrame() async throws {
        let (backend, transport) = try await makeBackend()
        do {
            _ = try await backend.request("storage", "status", timeout: .milliseconds(20))
            XCTFail("the request should have timed out")
        } catch {
            XCTAssertEqual(error as? TackyError, .timeout(module: "storage", method: "status"))
        }
        XCTAssertEqual(transport.sent.count, 1)

        // A reply that arrives late is dropped, not delivered anywhere.
        transport.answer(1, "late")
        await settle()
    }

    func testStopFailsPendingRequestsWithNotRunningAndEndsTheStreams() async throws {
        let (backend, transport) = try await makeBackend()
        let stream = await backend.events()
        let task = Task { try await backend.request("a", "x") }
        await waitUntil { transport.sent.count == 1 }
        await backend.stop()

        do {
            _ = try await task.value
            XCTFail("the request should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .notRunning)
        }

        var ended = true
        for await _ in stream {
            ended = false
        }
        XCTAssertTrue(ended)

        do {
            _ = try await backend.request("a", "x")
            XCTFail("a request after stop should throw at once")
        } catch {
            XCTAssertEqual(error as? TackyError, .notRunning)
        }
        XCTAssertEqual(transport.sent.count, 1)

        // A stream opened after the stop is already finished.
        let late = await backend.events()
        var lateEnded = true
        for await _ in late {
            lateEnded = false
        }
        XCTAssertTrue(lateEnded)
    }

    func testNotifyAfterStopSendsNothing() async throws {
        let (backend, transport) = try await makeBackend()
        await backend.stop()
        await backend.notify("account", "enable", ["acc": "a@b"])
        XCTAssertTrue(transport.sent.isEmpty)
    }

    // MARK: - The log

    func testTheLoggedFrameHidesSecretsAtAnyDepth() {
        let line = TackyBackend.loggable("register", "submit", [
            "token": "t1",
            "password": "hunter2",
            "values": ["username": "ann", "password": "hunter2"],
            "nested": ["pin": "1234", "keep": "yes"]
        ], token: 7)
        XCTAssertFalse(line.contains("hunter2"))
        XCTAssertFalse(line.contains("1234"))
        XCTAssertTrue(line.contains(#""keep":"yes""#))
        XCTAssertTrue(line.contains(#""token":"t1""#))
        XCTAssertTrue(line.hasSuffix(",7]"))
    }

    // Review 2026-09-29, L13: an account's FAST token and secret, and its
    // device-link token, reached the DEBUG trace in the clear.
    func testTheLoggedFrameHidesAnAccountsTokensAndSecret() {
        let line = TackyBackend.loggable("account", "set", [
            "acc": "ann@example.org",
            "token": "link-token",
            "fast_token": "fast-token",
            "secret": "s3cret"
        ], token: nil)
        XCTAssertFalse(line.contains("link-token"))
        XCTAssertFalse(line.contains("fast-token"))
        XCTAssertFalse(line.contains("s3cret"))
        XCTAssertTrue(line.contains("ann@example.org"))
    }

    // libtacky 1.3: a sync store value is the host's data (a draft's words).
    func testTheLoggedFrameHidesASyncStoreValue() {
        let line = TackyBackend.loggable("sync", "set", [
            "acc": "ann@example.org", "ns": "shared", "key": "draft/reed@example.org", "value": #"{"text":"meet at eight"}"#
        ], token: 4)
        XCTAssertFalse(line.contains("meet at eight"))
        XCTAssertTrue(line.contains("shared"), "the rest of the frame stays")
        // `value` is no secret elsewhere (a setting's).
        XCTAssertTrue(TackyBackend.loggable("setting", "set", ["key": "k", "value": "v1"], token: nil).contains("v1"))
    }

    // The TURN scan runs only where credentials can be, and a long frame is cut.
    func testOnlyACallsEventsAreScannedAndALongFrameIsCut() {
        let turn = #"["event","media","HostCommand",{"iceServers":["turn:u:p@198.51.100.4"]}]"#
        XCTAssertFalse(TackyBackend.loggableEvent(module: "media", raw: turn).contains("u:p@"))
        XCTAssertFalse(TackyBackend.loggableEvent(module: "calls", raw: turn).contains("u:p@"))
        let chat = #"["event","chatlist","Item",{"item":{"name":"turn:me@example.org"}}]"#
        XCTAssertEqual(TackyBackend.loggableEvent(module: "chatlist", raw: chat), chat)

        let long = String(repeating: "x", count: TackyBackend.loggedFrameLimit * 3)
        let cut = TackyBackend.loggableEvent(module: "message", raw: long)
        XCTAssertLessThan(cut.utf8.count, TackyBackend.loggedFrameLimit + 40)
        XCTAssertTrue(cut.hasSuffix("(\(long.utf8.count) bytes)"))
    }

    // BUG_84: a call's createPeer put the TURN login and password in every
    // diagnostics export.
    func testTheLoggedEventHidesTurnCredentials() {
        let line = TackyBackend.withoutTurnCredentials(
            #"["event","media","HostCommand",{"op":"createPeer","iceServers":["stun:198.51.100.4:5478","turn:1791503589%3Ad78c:clfnJUO2%3D@198.51.100.4:5478?transport=udp"]}]"#
        )
        XCTAssertFalse(line.contains("clfnJUO2"))
        XCTAssertTrue(line.contains(#""turn:<redacted>@198.51.100.4:5478?transport=udp""#))
        XCTAssertTrue(line.contains(#""stun:198.51.100.4:5478""#))
    }
}

// MARK: - Shared requests

extension TackyBackendTests {
    // web's api.ts `chatList`: a shared request still unanswered answers
    // whoever asks the same meanwhile; once answered, the next one is sent.
    func testASharedRequestOutAnswersEveryoneWhoAsksMeanwhile() async throws {
        let (backend, transport) = try await makeBackend()
        let first = Task { try await backend.exchange("chatlist", "get", ["acc": "a@b"], sharedAs: "list a@b") }
        await waitUntil { transport.sent.count == 1 }
        let second = Task { try await backend.exchange("chatlist", "get", ["acc": "a@b"], sharedAs: "list a@b") }
        let other = Task { try await backend.exchange("chatlist", "get", ["acc": "c@d"], sharedAs: "list c@d") }
        await waitUntil { transport.sent.count == 2 }
        await settle()
        XCTAssertEqual(transport.sent.count, 2, "the same key is not sent twice")

        transport.answer(1, ["row"])
        transport.answer(2, ["other"])
        let firstReply = try await first.value
        let secondReply = try await second.value
        let otherReply = try await other.value
        XCTAssertEqual(firstReply.reply, ["row"])
        XCTAssertEqual(secondReply.reply, ["row"])
        XCTAssertEqual(firstReply.token, secondReply.token, "one answer, named by its token")
        XCTAssertEqual(otherReply.reply, ["other"])

        let third = Task { try await backend.exchange("chatlist", "get", ["acc": "a@b"], sharedAs: "list a@b") }
        await waitUntil { transport.sent.count == 3 }
        transport.answer(3, ["new"])
        let thirdReply = try await third.value
        XCTAssertEqual(thirdReply.reply, ["new"])
    }

    func testOneSharerGivingUpLeavesTheRequestForTheOthers() async throws {
        let (backend, transport) = try await makeBackend()
        let first = Task { try await backend.request("chatlist", "get", sharedAs: "list") }
        await waitUntil { transport.sent.count == 1 }
        let second = Task { try await backend.request("chatlist", "get", sharedAs: "list") }
        await settle()
        first.cancel()
        do {
            _ = try await first.value
            XCTFail("the cancelled caller is answered with its cancellation")
        } catch is CancellationError {}
        transport.answer(1, "rows")
        let reply = try await second.value
        XCTAssertEqual(reply, "rows")
    }
}
