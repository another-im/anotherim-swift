import SwiftUI
import XCTest
@testable import AnotherIM

/// The one verification sheet: the ways each case offers, what each answer asks of libtacky, and that nothing is
/// trusted on any other path.
@MainActor
final class VerifySheetTests: XCTestCase {
    nonisolated private static let account = "me@example.org"
    nonisolated private static let peer = "ann@example.org"
    nonisolated private static let chat = "ann@example.org/phone"
    nonisolated private static let key = String(repeating: "aabbccdd", count: 8)
    nonisolated private static let otherKey = String(repeating: "deadbeef", count: 8)

    private func own(_ state: String, _ extra: TackyArgs = [:]) -> JSONValue {
        let known: TackyArgs = [
            "sid": "s1", "device": 7, "role": "initiator", "state": .string(state), "reason": "", "label": "Laptop", "fingerprint": .string(Self.key),
            "own_fingerprint": .string(Self.otherKey), "own_device": 1, "emoji": .array([]), "names": .array([]), "uri": "verify:s1", "by": "",
            "resource": "", "confirmed": false, "peer_confirmed": false, "mutual": false
        ]
        return .object(known.merging(extra) { $1 })
    }

    // MARK: Another device of the account

    private func ownSheet(_ session: JSONValue, way: VerifyOwnDevice.Way = .emoji) async throws -> (VerifyOwnDevice, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in session }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(Self.account), device: 7)
        return (VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), way: way), transport)
    }

    func testAnOwnDevicesWaysAndTheirAnswers() async throws {
        for way in [VerifyOwnDevice.Way.emoji, .fingerprint] {
            let (sheet, transport) = try await ownSheet(own("ready"), way: way)
            XCTAssertEqual(sheet.actions.map(\.title), ["They match", "They don’t match"])
            sheet.actions[0].run()
            await waitUntil { transport.last("verify", "confirm") != nil }
            XCTAssertEqual(transport.last("verify", "confirm")?.args, ["acc": .string(Self.account), "sid": "s1"])
            XCTAssertNil(transport.last("verify", "cancel"))

            sheet.actions[1].run()
            await waitUntil { transport.last("verify", "cancel") != nil }
            XCTAssertEqual(transport.last("verify", "cancel")?.args, ["acc": .string(Self.account), "sid": "s1", "reason": "mismatch"])
            XCTAssertNil(transport.last("omemo", "trust"), "libtacky trusts it, the app never does")
        }
        let (code, _) = try await ownSheet(own("ready"), way: .code)
        XCTAssertEqual(code.actions.map(\.title), ["Scan the other device’s code"])
    }

    func testAnOwnDevicesStates() async throws {
        func session(_ state: String, _ extra: TackyArgs = [:]) async throws -> TackyTypes.VerifySession {
            try await ownSheet(own(state, extra)).0.opened.session
        }
        let ready = try await session("ready")
        XCTAssertEqual(VerifyOwnDevice.ways(ready).map(\.id), [.emoji, .code, .fingerprint])
        XCTAssertNil(VerifyOwnDevice.outcome(ready))
        let manual = try await session("manual")
        XCTAssertEqual(VerifyOwnDevice.ways(manual).map(\.id), [.code, .fingerprint], "it cannot compare emoji")
        let done = try await session("done", ["mutual": true])
        XCTAssertEqual(VerifyOwnDevice.outcome(done), VerifyOutcome(kind: .verified, title: "Devices verified"))
        let oneWay = try await session("done")
        XCTAssertEqual(VerifyOwnDevice.outcome(oneWay)?.note, "Verify this device on the other one too")
        let mismatch = try await session("cancelled", ["reason": "mismatch"])
        XCTAssertEqual(VerifyOwnDevice.outcome(mismatch), VerifyOutcome(kind: .failed, title: "The emoji didn’t match"))

        let (waiting, _) = try await ownSheet(own("waiting"))
        XCTAssertTrue(waiting.actions.isEmpty, "nothing to answer before the keys crossed")
        let (confirmed, _) = try await ownSheet(own("ready", ["confirmed": true]))
        XCTAssertEqual(confirmed.actions.map(\.title), ["They don’t match"])
        let (noEmoji, _) = try await ownSheet(own("manual"))
        XCTAssertEqual(noEmoji.actions.map(\.title), ["They match", "They don’t match"], "the fingerprints in the emoji's place")
        let (ended, transport) = try await ownSheet(own("cancelled"))
        XCTAssertEqual(ended.actions.map(\.title), ["Try again"])
        ended.actions[0].run()
        await waitUntil { transport.calls("verify", "start").count == 2 }
        XCTAssertEqual(transport.last("verify", "start")?.args, ["acc": .string(Self.account), "device": 7])
    }

    func testAnOwnDevicesCodeIsScannedInItsSession() async throws {
        let (sheet, transport) = try await ownSheet(own("ready"))
        try await sheet.verify.scan("verify:theirs")
        XCTAssertEqual(transport.last("verify", "scan")?.args, ["acc": .string(Self.account), "sid": "s1", "uri": "verify:theirs"])
        XCTAssertEqual(VerifyOwnDevice.scanError(TackyError.backend("KEY_MISMATCH the key")), "The code’s key is not this device’s")
        XCTAssertEqual(VerifyOwnDevice.scanError(TackyError.backend("BAD_URI no")), "This code is from another verification")
    }

    // MARK: A contact

    private func contact(trust: String = "undecided") async throws -> (OMEMODevicesModel, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(Self.account)]
            case "account get": ["jid": .string(Self.account), "enabled": true]
            case "omemo trust_list": .array([Self.row(1, key: Self.key, trust: trust), Self.row(2, key: Self.otherKey, trust: "undecided")])
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = OMEMODevicesModel(env: env, owner: try BareJID(Self.account), peer: try BareJID(Self.peer))
        await model.refresh()
        return (model, transport)
    }

    nonisolated private static func row(_ device: Int, key: String, trust: String) -> JSONValue {
        ["jid": .string(peer), "device": .number(Double(device)), "active": true, "trust": .string(trust), "fingerprint": .string(key)]
    }

    func testAContactsCodeVerifiesTheDeviceItNamesAndNoOther() async throws {
        let (model, transport) = try await contact()
        let result = await model.verify(code: OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.key))
        XCTAssertEqual(result, .verified(1))
        XCTAssertEqual(result.outcome, VerifyOutcome(kind: .verified, title: "1 key verified"))
        XCTAssertEqual(transport.calls("omemo", "trust").count, 1)
        XCTAssertEqual(transport.last("omemo", "trust")?.args, [
            "acc": .string(Self.account), "jid": .string(Self.peer), "device": 1, "state": "trusted", "fingerprint": .string(Self.key)
        ])
    }

    func testACodeThatDoesNotMatchTrustsNothing() async throws {
        let (model, transport) = try await contact()
        let codes: [(String, OMEMOCodeResult)] = [
            (OMEMOKeyCode.uri(jid: "ben@example.org", device: 1, fingerprint: Self.key), .someoneElse),
            (OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.otherKey), .noMatch),
            (OMEMOKeyCode.uri(jid: Self.peer, device: 3, fingerprint: Self.key), .noMatch),
            ("hello", .noMatch)
        ]
        for (code, expected) in codes {
            let result = await model.verify(code: code)
            XCTAssertEqual(result, expected)
            XCTAssertEqual(result.outcome.kind, .failed)
        }
        XCTAssertNil(transport.last("omemo", "trust"))
    }

    func testAContactsKeyChangedBeforeTheScanIsNotVerified() async throws {
        let (model, transport) = try await contact()
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.module == "omemo", frame.method == "trust", let token = frame.token else {
                answers?(frame)
                return
            }
            transport?.fail(token, "ann@example.org/1 now has another key than the one shown")
        }
        let result = await model.verify(code: OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.key))
        XCTAssertEqual(result, .keyChanged)
        XCTAssertEqual(result.outcome, VerifyOutcome(kind: .failed, title: "The device changed its key. Check the new one"))
        XCTAssertEqual(transport.last("omemo", "trust")?.args["fingerprint"].stringValue, Self.key)
    }

    // MARK: The camera

    func testAScanLeftWithoutACodeReadsNothing() {
        var codes: [String] = []
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: VerifyScanPage { codes.append($0) })
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.rootViewController = nil
        window.isHidden = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(codes.isEmpty)
    }

    // MARK: A secret chat

    private func secret(_ extra: TackyArgs = [:], api: TackyAPI? = nil) async throws -> SecretSession {
        let entry = ChatEntry(.object(["jid": .string(Self.chat), "kind": "secret"]))
        let secret = SecretSession(owner: try BareJID(Self.account), entry: entry, api: { api })
        await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object(state(extra)))))
        return secret
    }

    private func state(_ extra: TackyArgs) -> TackyArgs {
        let known: TackyArgs = [
            "acc": .string(Self.account), "jid": .string(Self.chat), "state": "encrypted", "trust": "untrusted", "fingerprint": .string(Self.key),
            "emoji": "", "ssid": "", "ssid_bold": "", "by": "", "fingerprint_changed": false, "smp": "none", "smp_question": ""
        ]
        return known.merging(extra) { $1 }
    }

    private func smp(_ phase: String, question: String = "") -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "otr", name: "<Smp>", args: [
            "acc": .string(Self.account), "jid": .string(Self.chat), "phase": .string(phase), "question": .string(question)
        ]))
    }

    private func args(_ extra: TackyArgs = [:]) -> JSONValue {
        .object(extra.merging(["acc": .string(Self.account), "jid": .string(Self.chat)]) { $1 })
    }

    func testASecretChatsQuestionAndItsAnswers() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let secret = try await secret(api: TackyAPI(backend: backend))
        let sheet = VerifySecretChat(secret: secret, name: "Ann")
        XCTAssertEqual(VerifySecretChat.ways.map(\.id), [.question, .fingerprints])
        XCTAssertEqual(sheet.actions.map(\.title), ["Verify"])
        XCTAssertEqual(sheet.actions.first?.isEnabled, false, "nothing typed yet")

        try await secret.ask(" Which bird? ", answer: " duck ")
        XCTAssertEqual(transport.last("otr", "smp_start")?.args, args(["secret": "duck", "question": "Which bird?"]))
        await secret.handle(smp("asked", question: "Which street?"))
        XCTAssertEqual(sheet.actions.map(\.title), ["Answer", "Decline"])
        try await secret.reply(" Elm ")
        XCTAssertEqual(transport.last("otr", "smp_respond")?.args, args(["secret": "Elm"]))
        await secret.handle(smp("progress"))
        XCTAssertEqual(sheet.actions.map(\.title), ["Cancel"])
        sheet.actions[0].run()
        await waitUntil { transport.last("otr", "smp_abort") != nil }
        XCTAssertEqual(transport.last("otr", "smp_abort")?.args, args())

        XCTAssertEqual(VerifySecretChat.outcome(.succeeded, name: "Ann")?.kind, .verified)
        XCTAssertEqual(VerifySecretChat.outcome(.failed, name: "Ann")?.kind, .failed)
        XCTAssertEqual(VerifySecretChat.outcome(.aborted, name: "Ann")?.kind, .cancelled)
        await secret.handle(smp("failed"))
        XCTAssertEqual(sheet.actions.map(\.title), ["Try again"])
        sheet.actions[0].run()
        XCTAssertEqual(secret.check, .none)
        XCTAssertNil(transport.last("otr", "verify"))
    }

    func testASecretChatsFingerprintsPassTheKeyOnScreen() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let secret = try await secret(api: TackyAPI(backend: backend))
        let sheet = VerifySecretChat(secret: secret, name: "Ann", way: .fingerprints)
        XCTAssertEqual(sheet.actions.map(\.title), ["They match"])
        sheet.actions[0].run()
        await waitUntil { transport.calls("otr", "verify").count == 1 }
        XCTAssertEqual(transport.last("otr", "verify")?.args, args(["fingerprint": .string(Self.key), "value": 1]))

        await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object(state(["trust": "manual"])))))
        XCTAssertEqual(sheet.actions.map(\.title), ["Mark as not verified"])
        sheet.actions[0].run()
        await waitUntil { transport.calls("otr", "verify").count == 2 }
        XCTAssertEqual(transport.last("otr", "verify")?.args, args(["fingerprint": .string(Self.key), "value": 0]))
    }

    func testASecretChatsChangedKey() async throws {
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "the key has changed")
        }
        let secret = try await secret(["fingerprint_changed": true], api: TackyAPI(backend: backend))
        let sheet = VerifySecretChat(secret: secret, name: "Ann")
        XCTAssertEqual(sheet.actions.map(\.title), ["They match", "Keep unverified"], "the fingerprints come first")
        do {
            try await secret.mark(Self.key, verified: true)
            XCTFail("refused")
        } catch {
            XCTAssertEqual(transport.last("otr", "verify")?.args["fingerprint"].stringValue, Self.key)
        }
        XCTAssertNil(VerifySecretChat.outcome(matched: nil, key: Self.key), "a refused key is not verified")
        XCTAssertEqual(VerifySecretChat.outcome(matched: Self.key, key: Self.key)?.kind, .verified)
        XCTAssertNil(VerifySecretChat.outcome(matched: Self.key, key: Self.otherKey), "nor is one that came after")
    }

    func testASecretChatThatEndedAnswersNothing() async throws {
        let secret = try await secret(["state": "finished", "by": "peer"])
        XCTAssertTrue(VerifySecretChat(secret: secret, name: "Ann").actions.isEmpty)
    }
}
