import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The one verification sheet: the ways each case offers, what each answer asks of libtacky, and that nothing is
/// trusted on any other path.
@MainActor
final class VerifySheetTests: XCTestCase {
    nonisolated private static let account = "me@example.org"
    nonisolated private static let peer = "ann@example.org"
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

    private func ownSheet(
        _ session: JSONValue,
        way: VerifyOwnDevice.Way = .emoji,
        draft: VerifyOwnDraft? = nil
    ) async throws -> (VerifyOwnDevice, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in session }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(Self.account), device: 7)
        return (VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), draft: draft ?? VerifyOwnDraft(way: way)), transport)
    }

    /// an answer that waits for the test, to see what is refused meanwhile
    private func hold(_ transport: FakeTransport, _ method: String) {
        let answers = transport.onSend
        transport.onSend = { frame in
            if frame.method != method { answers?(frame) }
        }
    }

    func testAnOwnDevicesWaysAndTheirAnswers() async throws {
        for way in [VerifyOwnDevice.Way.emoji, .fingerprint] {
            let draft = VerifyOwnDraft(way: way)
            let (sheet, transport) = try await ownSheet(own("ready"), draft: draft)
            XCTAssertEqual(sheet.actions.map(\.title), ["They match", "They don’t match"])
            sheet.actions[0].run()
            await waitUntil { transport.last("verify", "confirm") != nil }
            XCTAssertEqual(transport.last("verify", "confirm")?.args, ["acc": .string(Self.account), "sid": "s1"])
            XCTAssertNil(transport.last("verify", "cancel"))

            await verifySettles { !draft.work.isBusy }
            sheet.actions[1].run()
            await waitUntil { transport.last("verify", "cancel") != nil }
            XCTAssertEqual(transport.last("verify", "cancel")?.args, ["acc": .string(Self.account), "sid": "s1", "reason": "mismatch"])
            XCTAssertNil(transport.last("omemo", "trust"), "libtacky trusts it, the app never does")
        }
        let (code, _) = try await ownSheet(own("ready"), way: .code)
        XCTAssertEqual(code.actions.map(\.title), ["Scan the code", "Paste the code"])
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
        sheet.scan("  ")
        sheet.scan(" verify:theirs\n")
        await waitUntil { transport.last("verify", "scan") != nil }
        XCTAssertEqual(transport.calls("verify", "scan").count, 1, "nothing to read in spaces")
        XCTAssertEqual(transport.last("verify", "scan")?.args, ["acc": .string(Self.account), "sid": "s1", "uri": "verify:theirs"])
    }

    func testAnAnswerWaitsForTheOneBefore() async throws {
        let draft = VerifyOwnDraft()
        let work = draft.work
        let (sheet, transport) = try await ownSheet(own("ready"), draft: draft)
        hold(transport, "scan")
        sheet.scan("verify:theirs")
        await waitUntil { transport.last("verify", "scan") != nil }
        XCTAssertTrue(work.isBusy)
        sheet.scan("verify:again")
        sheet.actions[0].run()
        transport.fail(try XCTUnwrap(transport.last("verify", "scan")?.token), "BAD_URI: not a code")
        await verifySettles { !work.isBusy }
        XCTAssertEqual(work.error, "Couldn’t read that code. Use the one on your other device")
        XCTAssertEqual(transport.calls("verify", "scan").count, 1)
        XCTAssertNil(transport.last("verify", "confirm"))
    }

    func testReturnSendsOnlyAContactsPastedCode() async {
        XCTAssertFalse(VerifyPasteRow(paste: .constant(VerifyPaste()), isWorking: false) {}.usesOnReturn, "the own device's has Use alone")
        for (usesOnReturn, count) in [(false, 0), (true, 1)] {
            var used = 0
            let window = verifyWindow(VerifyPasteRow(paste: .constant(.opened("verify:theirs")), isWorking: false, usesOnReturn: usesOnReturn) { used += 1 })
            await verifySettles { window.firstField != nil }
            window.firstField?.sendActions(for: .editingDidEndOnExit)
            try? await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(used, count)
            window.isHidden = true
        }
    }

    func testACodeThatCannotBeDrawnIsNoImage() {
        XCTAssertNotNil(VerifyCodeImage.image("verify:s1"))
        XCTAssertNil(VerifyCodeImage.image(""))
        XCTAssertNil(VerifyCodeImage.image(String(repeating: "a", count: 5000)), "more than a code holds")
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
            ("hello", .unreadable),
            ("xmpp:\(Self.peer)?omemo-sid-1=norma", .unreadable)
        ]
        for (code, expected) in codes {
            let result = await model.verify(code: code)
            XCTAssertEqual(result, expected)
            XCTAssertEqual(result.outcome.kind, .failed)
        }
        XCTAssertNil(transport.last("omemo", "trust"))
    }

    /// `omemo trust` of these devices refused
    private func refuse(_ transport: FakeTransport, _ devices: Set<Int>, _ words: String) {
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.module == "omemo", frame.method == "trust", let token = frame.token, devices.contains(frame.args["device"].intValue) else {
                answers?(frame)
                return
            }
            transport?.fail(token, words)
        }
    }

    /// a group's member is read by the same model
    func testAContactsRefusedKeyIsNeverVerified() async throws {
        let one = OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.key)
        let changed = "The device changed its key. Check the new one"
        for (words, expected, title) in [
            ("ann@example.org/1 now has another key than the one shown", OMEMOCodeResult.keyChanged, changed),
            ("compromised is sticky", .keyChanged, changed),
            ("no trust row for ann@example.org/1", .failed, "Couldn’t verify"),
            ("OWN_VERIFY: a device of this account is trusted only by comparing keys", .failed, "Couldn’t verify"),
            ("database is locked", .failed, "Couldn’t verify")
        ] {
            let (model, transport) = try await contact()
            refuse(transport, [1], words)
            let reader = VerifyCodeReader(model: model)
            let result = await reader.read(one)
            XCTAssertEqual(result, expected, words)
            XCTAssertEqual(result?.outcome, VerifyOutcome(kind: .failed, title: title), words)
            XCTAssertEqual(VerifyContact(reader: reader, name: "Ann").actions.map(\.title), ["Try again"])
            XCTAssertEqual(transport.last("omemo", "trust")?.args["fingerprint"].stringValue, Self.key)
        }
    }

    func testOneOfTwoKeysRefusedIsNotBothVerified() async throws {
        let (model, transport) = try await contact()
        refuse(transport, [2], "database is locked")
        let result = await model.verify(code: "\(OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.key));omemo-sid-2=\(Self.otherKey)")
        XCTAssertEqual(result, .partly)
        XCTAssertEqual(result.outcome, VerifyOutcome(kind: .failed, title: "Some keys were not verified"))
        XCTAssertEqual(transport.calls("omemo", "trust").count, 2)
    }

    /// the list as libtacky says it now, told by an event
    private func rekey(_ model: OMEMODevicesModel, _ transport: FakeTransport, _ rows: [JSONValue]) async {
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.method == "trust_list", let token = frame.token else {
                answers?(frame)
                return
            }
            transport?.answer(token, .array(rows))
        }
        await model.refresh()
    }

    func testAContactsResultGoesWithTheKeyItWasAbout() async throws {
        let (model, transport) = try await contact()
        let reader = VerifyCodeReader(model: model)
        let sheet = VerifyContact(reader: reader, name: "Ann")
        let code = OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.key)
        let read = await reader.read(code)
        XCTAssertEqual(read, .verified(1))
        XCTAssertTrue(sheet.actions.isEmpty)

        let first = Self.row(1, key: Self.key, trust: "trusted")
        await rekey(model, transport, [first, Self.row(2, key: Self.otherKey, trust: "untrusted"), Self.row(3, key: Self.key, trust: "undecided")])
        XCTAssertEqual(reader.result, .verified(1), "no key changed")
        await rekey(model, transport, [Self.row(1, key: Self.otherKey, trust: "undecided")])
        XCTAssertNil(reader.result)
        XCTAssertEqual(sheet.actions.map(\.title), ["Scan theirs", "Paste the code"])
        await rekey(model, transport, [first])
        XCTAssertNil(reader.result, "nor does it come back with the key")

        _ = await reader.read("hello")
        XCTAssertEqual(reader.result, .unreadable)
        XCTAssertEqual(sheet.actions.map(\.title), ["Try again"])
        sheet.actions[0].run()
        XCTAssertNil(reader.result)
    }

    func testAContactsCodesAreReadOneAtATime() async throws {
        let (model, transport) = try await contact()
        let reader = VerifyCodeReader(model: model)
        hold(transport, "trust")
        let code = OMEMOKeyCode.uri(jid: Self.peer, device: 1, fingerprint: Self.key)
        let first = Task { await reader.read(code) }
        await waitUntil { transport.last("omemo", "trust") != nil }
        let second = await reader.read(code)
        XCTAssertNil(second)
        XCTAssertEqual(transport.calls("omemo", "trust").count, 1)

        await rekey(model, transport, [Self.row(1, key: Self.otherKey, trust: "undecided")])
        transport.answer(try XCTUnwrap(transport.last("omemo", "trust")?.token), "")
        let result = await first.value
        XCTAssertEqual(result, .keyChanged, "the key it verified is gone")
        XCTAssertFalse(reader.isBusy)
    }

    // MARK: A group's member

    private func answerRoom(_ transport: FakeTransport, members: [String]) {
        let account = Self.account
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]

            case "omemo room_status": [
                "jid": "team@conf.example.org", "eligible": .bool(!members.isEmpty), "enabled": .bool(!members.isEmpty),
                "members": .array(members.map { ["jid": .string($0), "keys": 1] }),
                "member_list": "complete", "profile": "v2", "reasons": members.isEmpty ? ["not_members_only"] : [], "unreachable": []
            ]

            default: .null
            }
        }
    }

    func testAMembersSheetStaysWhenTheirSectionGoes() async throws {
        let transport = FakeTransport()
        answerRoom(transport, members: [Self.peer])
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let owner = try BareJID(Self.account)
        let room = RoomViewModel(appEnv: env, owner: owner, room: try BareJID("team@conf.example.org"))
        await room.start()
        await verifySettles { room.state.omemo?.members.count == 1 }
        let member = RoomEncryptionScreen.VerifiedMember(reader: VerifyCodeReader(model: OMEMODevicesModel(env: env, owner: owner, peer: try BareJID(Self.peer))), name: "Ann")
        let window = verifyWindow(RouterView { _ in RoomEncryptionScreen(room: room, verified: member) }.environmentObject(env))
        defer { window.isHidden = true }
        await verifySettles { window.rootViewController?.presentedViewController != nil }

        answerRoom(transport, members: [])
        await room.setEncryption(false)
        XCTAssertEqual(room.state.omemo?.eligible, false)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotNil(window.rootViewController?.presentedViewController)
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
}
