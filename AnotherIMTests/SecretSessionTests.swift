@testable import AnotherIM
import XCTest

@MainActor
final class SecretSessionTests: XCTestCase {
    nonisolated private static let account = "me@example.org"
    nonisolated private static let chat = "ann@example.org/phone"
    nonisolated private static let print = "AAAAAAAA BBBBBBBB CCCCCCCC DDDDDDDD EEEEEEEE"
    private let me = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    nonisolated private static func state(_ state: String, _ extra: TackyArgs = [:]) -> TackyArgs {
        let known: TackyArgs = [
            "state": .string(state), "trust": "untrusted", "fingerprint": .string(print), "emoji": "🐶 🐱", "ssid": "", "ssid_bold": "",
            "by": "", "fingerprint_changed": false, "smp": "none", "smp_question": ""
        ]
        return known.merging(extra) { $1 }
    }

    private func event(_ name: String, _ args: TackyArgs, jid: String = chat) -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "otr", name: name, args: .object(args.merging(["acc": .string(Self.account), "jid": .string(jid)]) { $1 })))
    }

    private func session(_ row: TackyArgs = ["otr_state": "encrypted", "otr_trust": "untrusted"], api: TackyAPI? = nil) -> SecretSession {
        let entry = ChatEntry(.object(row.merging(["jid": .string(Self.chat), "kind": "secret"]) { $1 }))
        return SecretSession(owner: me, entry: entry, api: { api })
    }

    func testTheRowSpeaksUntilTheStateIsRead() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in .object(Self.state("encrypted", ["trust": "smp"])) }
        XCTAssertEqual(session([:]).phase, .plaintext)
        XCTAssertEqual(session(["otr_state": "pending"]).phase, .requested)
        XCTAssertEqual(session(["otr_state": "encrypted", "otr_fingerprint_changed": true]).phase, .keyChanged)

        let secret = session(["otr_state": "awaiting"], api: TackyAPI(backend: backend))
        XCTAssertEqual(secret.phase, .awaiting)
        await secret.read()
        XCTAssertEqual(secret.phase, .encrypted(.smp))
        XCTAssertEqual(secret.state.fingerprint, Self.print)
        XCTAssertEqual(transport.last("otr", "state")?.args, ["acc": .string(Self.account), "jid": .string(Self.chat)])
    }

    func testTheStateEventMovesThePhase() async {
        let secret = session()
        let steps: [(TackyArgs, SecretSession.Phase)] = [
            (Self.state("pending"), .requested),
            (Self.state("awaiting"), .awaiting),
            (Self.state("encrypted"), .encrypted(.untrusted)),
            (Self.state("encrypted", ["trust": "manual"]), .encrypted(.manual)),
            (Self.state("encrypted", ["fingerprint_changed": true]), .keyChanged),
            (Self.state("finished", ["by": "peer"]), .finished(byPeer: true)),
            (Self.state("finished", ["by": "us"]), .finished(byPeer: false)),
            (Self.state("plaintext"), .plaintext)
        ]
        for (args, phase) in steps {
            await secret.handle(event("<State>", args))
            XCTAssertEqual(secret.phase, phase)
        }
    }

    func testAnAnswerOlderThanAnEventIsDropped() async throws {
        let (backend, transport) = try await makeBackend()
        let secret = session(api: TackyAPI(backend: backend))
        let read = Task { await secret.read() }
        await waitUntil { transport.last("otr", "state") != nil }
        await secret.handle(event("<State>", Self.state("finished", ["by": "peer"])))
        transport.answer(try XCTUnwrap(transport.last("otr", "state")?.token), .object(Self.state("encrypted")))
        await read.value
        XCTAssertEqual(secret.phase, .finished(byPeer: true))
    }

    func testTheirQuestionAndItsResult() async {
        let secret = session()
        await secret.handle(event("<Smp>", ["phase": "asked", "question": "Where did we meet?"]))
        XCTAssertEqual(secret.check, .asked(question: "Where did we meet?"))
        await secret.handle(event("<Smp>", ["phase": "progress", "question": ""]))
        await secret.handle(event("<State>", Self.state("encrypted", ["smp": "running"])))
        XCTAssertEqual(secret.check, .running)
        await secret.handle(event("<Smp>", ["phase": "succeeded", "question": ""]))
        await secret.handle(event("<State>", Self.state("encrypted", ["trust": "smp"])))
        XCTAssertEqual(secret.check, .succeeded, "the result stays")
        XCTAssertEqual(secret.phase, .encrypted(.smp))
        secret.closeCheck()
        XCTAssertEqual(secret.check, .none)

        for (phase, check) in [("failed", SecretSession.Check.failed), ("aborted", .aborted)] {
            await secret.handle(event("<Smp>", ["phase": .string(phase), "question": ""]))
            XCTAssertEqual(secret.check, check)
        }
        await secret.handle(event("<State>", Self.state("finished", ["by": "peer"])))
        XCTAssertEqual(secret.check, .none, "no session, no verification")
    }

    func testAQuestionMissedIsFoundInTheState() async {
        let secret = session()
        await secret.handle(event("<State>", Self.state("encrypted", ["smp": "asked", "smp_question": "Which street?"])))
        XCTAssertEqual(secret.check, .asked(question: "Which street?"))
        await secret.handle(event("<State>", Self.state("encrypted")))
        XCTAssertEqual(secret.check, .none, "taken back")
    }

    func testAFailureStaysUntilTheNextTry() async {
        let secret = session(["otr_state": "awaiting"])
        await secret.handle(event("<Error>", ["text": "no answer from the device"]))
        await secret.handle(event("<State>", Self.state("plaintext")))
        XCTAssertEqual(secret.failure, .noAnswer)
        await secret.handle(event("<State>", Self.state("awaiting")))
        XCTAssertNil(secret.failure)
        await secret.handle(event("<Error>", ["text": "the device could not be reached"]))
        XCTAssertEqual(secret.failure, .unreachable)
        await secret.handle(event("<Error>", ["text": "an unreadable encrypted message arrived; the peer was told"]))
        XCTAssertEqual(secret.failure, .unreadable)
        await secret.handle(event("<Error>", ["text": "type your password here"]))
        XCTAssertEqual(secret.failure, .peer("type your password here"))
        secret.closeFailure()
        XCTAssertNil(secret.failure)
    }

    func testOnlyItsOwnChatAndWhatMayHaveLostTheSession() {
        func wants(_ event: XMPPEvent) -> Bool { SecretSession.wants(event, owner: me, chat: Self.chat) }
        XCTAssertTrue(wants(event("<State>", Self.state("encrypted"))))
        XCTAssertFalse(wants(event("<State>", Self.state("encrypted"), jid: "ann@example.org/laptop")))
        XCTAssertTrue(wants(XMPPEvent(TackyEvent(module: "storage", name: "Unlocked", args: ["tier": "main"]))))
        XCTAssertFalse(wants(XMPPEvent(TackyEvent(module: "storage", name: "Unlocked", args: ["tier": "call"]))))
        XCTAssertTrue(wants(XMPPEvent(account: me, kind: .connectionState(.ready), raw: TackyEvent(module: "conn", name: "State", args: [:]))))
    }

    func testASessionLostWhileTheMessagesWereClosedIsSeenAtTheUnlock() async throws {
        let (runtime, transport) = try await makeRuntime()
        let answer = AnswerBox(.object(Self.state("encrypted")))
        transport.answerRequests { frame in frame.module == "otr" ? answer.value : "" }
        let api = await runtime.api
        let secret = session(api: api)
        await secret.start(runtime: runtime)
        XCTAssertEqual(secret.phase, .encrypted(.untrusted))
        answer.value = .object(Self.state("plaintext"))
        transport.emit("storage", "<Unlocked>", ["tier": "main"])
        await waitUntil { await MainActor.run { secret.phase == .plaintext } }
        secret.stop()
    }

    func testARequestIsTyped() {
        XCTAssertEqual(event("<Request>", ["name": "Ann"]).kind, .otrRequest(jid: Self.chat, name: "Ann"))
    }

    func testStartAnswersTheDevicesChatOrSaysWhyNot() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in .string(Self.chat) }
        let started = try await api.otrStart(Self.account, jid: "ann@example.org")
        XCTAssertEqual(started, Self.chat)
        XCTAssertEqual(transport.last("otr", "start")?.args, ["acc": .string(Self.account), "jid": "ann@example.org"])

        let refusals: [(String, SecretChatRefusal)] = [
            ("disabled", .disabled), ("muc", .muc), ("stranger", .stranger), ("self", .`self`), ("offline", .offline)
        ]
        for (why, refusal) in refusals {
            XCTAssertEqual(SecretChatRefusal(TackyError.backend("no secret chat with ann@example.org/a: muc: \(why)")), refusal)
        }
        XCTAssertNil(SecretChatRefusal(TackyError.backend("no secret chat with ann@example.org/offline")))
        XCTAssertNil(SecretChatRefusal(TackyError.notRunning))

        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            transport.fail(token, "no secret chat with ann@example.org: offline")
        }
        do {
            _ = try await api.otrStart(Self.account, jid: "ann@example.org")
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? SecretChatRefusal, .offline)
        }
    }

    func testTheVerbsOnTheWire() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in frame.method == "resources" ? [.string(Self.chat)] : .string(Self.print) }
        let api = TackyAPI(backend: backend)
        let acc = Self.account
        func args(_ extra: TackyArgs = [:]) -> JSONValue {
            .object(extra.merging(["acc": .string(acc), "jid": .string(Self.chat)]) { $1 })
        }

        let devices = try await api.otrResources(acc, jid: "ann@example.org")
        XCTAssertEqual(devices, [Self.chat])
        let own = try await api.otrOwnFingerprint(acc)
        XCTAssertEqual(own, Self.print)
        XCTAssertEqual(transport.last("otr", "fingerprint")?.args, ["acc": .string(acc)])

        try await api.otrAccept(acc, jid: Self.chat)
        try await api.otrDecline(acc, jid: Self.chat)
        try await api.otrEnd(acc, jid: Self.chat)
        try await api.otrForget(acc, jid: Self.chat)
        try await api.otrSmpAbort(acc, jid: Self.chat)
        for method in ["accept", "decline", "end", "forget", "smp_abort"] {
            XCTAssertEqual(transport.last("otr", method)?.args, args(), method)
        }
        try await api.otrVerify(acc, jid: Self.chat, fingerprint: Self.print, verified: true)
        XCTAssertEqual(transport.last("otr", "verify")?.args, args(["fingerprint": .string(Self.print), "value": 1]))
        try await api.otrSmpStart(acc, jid: Self.chat, secret: "duck")
        XCTAssertEqual(transport.last("otr", "smp_start")?.args, args(["secret": "duck"]))
        try await api.otrSmpStart(acc, jid: Self.chat, secret: "duck", question: "Which bird?")
        XCTAssertEqual(transport.last("otr", "smp_start")?.args, args(["secret": "duck", "question": "Which bird?"]))
        try await api.otrSmpRespond(acc, jid: Self.chat, secret: "duck")
        XCTAssertEqual(transport.last("otr", "smp_respond")?.args, args(["secret": "duck"]))
    }
}

private final class AnswerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: JSONValue
    init(_ value: JSONValue) { stored = value }
    var value: JSONValue {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
