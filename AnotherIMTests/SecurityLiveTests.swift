import AnotherFormat
import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// `SecurityClient.live`: a chat's and the account's keys from the trust
/// lists, the events that change them, each key action's frame, the
/// certificates and their question, and the CAPTCHA queue.
@MainActor
final class SecurityLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }
    private var club: ChatID { ChatID(account: me, jid: "club@conference.example.org") }

    private func expectError<T>(_ work: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async -> Error? {
        do {
            _ = try await work()
            XCTFail("expected an error", file: file, line: line)
            return nil
        } catch {
            return error
        }
    }

    private func certificate(_ extra: [String: JSONValue] = [:], scope: UntrustedCertificate.Scope? = nil) -> UntrustedCertificate {
        var args: [String: JSONValue] = [
            "acc": "me@example.org", "source": "xmpp", "host": "example.org", "reason": "self_signed", "sha256": "AB:CD",
            "subject": "CN=example.org", "issuer": "CN=Example CA", "not_before": 1_700_000_000, "not_after": 1_800_000_000,
            "changed": true, "previous_sha256": "EF:01", "exception_ended": true
        ]
        for (key, value) in extra { args[key] = value }
        return UntrustedCertificate(.object(args), scope: scope)
    }

    func testAContactsKeysAreTheirTrustListAndOurDevice() async throws {
        let answers = Answers()
        answers["omemo trust_list"] = [
            [
                "jid": "Alice@example.org", "device": 7, "active": true, "fingerprint": "ab", "trust": "trusted", "label": "Phone",
                "verified": true, "last_active": 1_700_000_000, "profiles": ["omemo2"]
            ],
            ["jid": "alice@example.org", "device": 8, "trust": "undecided", "pending": "untrusted", "new_fingerprint": "cd"]
        ]
        answers["omemo device_id"] = 42
        answers["omemo own_fingerprint"] = "ff"
        answers["omemo device_label"] = "My phone"
        answers["omemo is_enabled"] = true
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = SecurityClient.live(env)

        let security = await client.chat(alice)
        XCTAssertEqual(security.encrypted, true)
        XCTAssertNil(security.room)
        XCTAssertEqual(security.own, OwnDevice(device: 42, fingerprint: "ff", label: "My phone"))
        XCTAssertEqual(transport.args("omemo", "device_label")["device"].intValue, 42)
        var phone = KeyDevice(
            owner: "alice@example.org", device: 7, label: "Phone", fingerprint: "ab", active: true, trust: .trusted, verified: true,
            lastActive: Date(timeIntervalSince1970: 1_700_000_000)
        )
        phone.versions = ["omemo2"]
        let old = KeyDevice(owner: "alice@example.org", device: 8, active: false, trust: .untrusted, newFingerprint: "cd")
        XCTAssertEqual(security.devices, [phone, old], "a refusal made before the key is the trust shown")

        answers.refuse("omemo is_enabled")
        answers["omemo device_id"] = 0
        transport.clear()
        let unknown = await client.chat(alice)
        XCTAssertNil(unknown.encrypted, "not known")
        XCTAssertEqual(unknown.own.label, "")
        XCTAssertTrue(transport.calls("omemo", "device_label").isEmpty, "no device yet: no label")
    }

    func testARoomsKeysAreItsMembersAndItsStatus() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "club@conference.example.org?join", "groupchat": true]]
        answers["omemo trust_list"] = [["jid": "Bob@example.org", "device": 3, "active": true, "trust": "blind"]]
        answers["omemo room_status"] = [
            "enabled": true, "reasons": ["not_members_only", "something_new"], "member_list": "partial",
            "members": [["jid": "Bob@example.org", "attention": true], ["jid": "carol@example.org"]],
            "unreachable": [["jid": "dave@example.org", "reason": "no keys"]]
        ]
        answers["omemo mode"] = "modern"
        let (env, _, _) = try await liveEnvironment(answers)
        let client = SecurityClient.live(env)

        let security = await client.chat(club)
        XCTAssertEqual(security.encrypted, true)
        XCTAssertEqual(security.devices, [KeyDevice(owner: "bob@example.org", device: 3, trust: .trusted)], "a room's devices are each member's")
        XCTAssertEqual(security.room, RoomEncryption(
            obstacles: [.notMembersOnly, .unknown], mode: .modern, partialMembers: true, memberCount: 2,
            attention: ["bob@example.org"], unreachable: [RoomEncryption.Unreachable(jid: "dave@example.org", reason: "no keys")]
        ))

        answers["omemo room_status"] = ["enabled": false, "member_list": "complete"]
        answers.refuse("omemo mode")
        let complete = await client.chat(club)
        XCTAssertEqual(complete.encrypted, false)
        XCTAssertEqual(complete.room, RoomEncryption(mode: nil), "a complete list, no mode known")

        answers.refuse("omemo room_status")
        let unknown = await client.chat(club)
        XCTAssertNil(unknown.encrypted)
        XCTAssertEqual(unknown.room, RoomEncryption(obstacles: [.unknown], mode: nil))
    }

    func testARoomOnlyBookmarkedIsARoomToo() async throws {
        let answers = Answers()
        answers["bookmarks get"] = [["jid": "Club@conference.example.org"]]
        answers["omemo room_status"] = ["enabled": true]
        let (env, transport, _) = try await liveEnvironment(answers)
        let security = await SecurityClient.live(env).chat(club)
        XCTAssertNotNil(security.room)
        XCTAssertTrue(transport.calls("omemo", "is_enabled").isEmpty)

        let contact = await SecurityClient.live(env).chat(alice)
        XCTAssertNil(contact.room, "neither listed nor bookmarked")
    }

    func testTheKeyEventsChangeThePageWhichAsksForTheState() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(SecurityClient.live(env).changes(alice))
        defer { changes.stop() }
        await waitUntil { transport.calls("omemo", "pull").count == 3 }
        XCTAssertEqual(transport.calls("omemo", "pull").map { $0.args["event"].stringValue }, ["TrustList", "Enabled", "BlindTrust"])

        let concerning: [(String, String, TackyArgs)] = [
            ("omemo", "TrustList", ["jid": "bob@example.org"]), ("omemo", "TrustChanged", [:]), ("omemo", "FingerprintChanged", [:]),
            ("omemo", "Enabled", [:]), ("omemo", "BlindTrust", [:]), ("omemo", "IdentityReady", [:]),
            ("conn", "State", ["state": "connected"]), ("muc", "Joined", ["jid": "Alice@example.org", "nick": "ada"])
        ]
        for (index, (module, name, args)) in concerning.enumerated() {
            transport.emit(module, name, acc: me, args)
            await waitUntil { await changes.values.count == index + 1 }
        }
        transport.emit("conn", "State", acc: me, ["state": "connecting"])
        transport.emit("muc", "Joined", acc: me, ["jid": "club@conference.example.org", "nick": "ada"])
        transport.emit("message", "New", acc: me, ["jid": "alice@example.org", "message": ["timestamp": 1]])
        transport.emit("omemo", "TrustChanged", acc: "work@example.com")
        await settle()
        XCTAssertEqual(changes.values.count, concerning.count, "a connection not ready, another room, another kind, another account")
    }

    func testTheChatsKeyActionsSendTheirFrames() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = SecurityClient.live(env)
        let bob = ChatID(account: me, jid: "bob@example.org")

        try await client.setEncrypted(alice, false)
        XCTAssertEqual(transport.args("omemo", "set_enabled")["value"].boolValue, false)
        try await client.setMode(club, .auto)
        XCTAssertEqual(transport.args("omemo", "set_mode")["mode"].stringValue, "auto")
        await client.setTrust(bob, 3, .untrusted)
        let trust = transport.args("omemo", "trust")
        XCTAssertEqual([trust["jid"].stringValue, trust["state"].stringValue], ["bob@example.org", "untrusted"])
        XCTAssertEqual(trust["device"].intValue, 3)
        try await client.acceptKey(bob, 3, "ab")
        XCTAssertEqual(transport.args("omemo", "accept_identity")["fingerprint"].stringValue, "ab")
        try await client.resetSessions(alice)
        XCTAssertEqual(transport.args("omemo", "reset_sessions")["jid"].stringValue, "alice@example.org")

        for method in ["set_enabled", "set_mode", "accept_identity", "reset_sessions"] {
            answers.refuse("omemo \(method)", method)
        }
        let enabled = await expectError { try await client.setEncrypted(alice, true) }
        XCTAssertEqual(enabled as? XMPPError, XMPPError(.backend, "set_enabled"))
        let mode = await expectError { try await client.setMode(club, .legacy) }
        XCTAssertEqual(mode as? XMPPError, XMPPError(.backend, "set_mode"))
        let accepted = await expectError { try await client.acceptKey(bob, 3, "ab") }
        XCTAssertEqual(accepted as? XMPPError, XMPPError(.backend, "accept_identity"))
        let reset = await expectError { try await client.resetSessions(alice) }
        XCTAssertEqual(reset as? XMPPError, XMPPError(.backend, "reset_sessions"))
    }

    func testTheAccountsKeysLeaveThisDeviceOut() async throws {
        let answers = Answers()
        answers["omemo trust_list"] = [
            ["jid": "me@example.org", "device": 42, "active": true, "fingerprint": "ff", "label": "This iPhone", "trust": "trusted"],
            ["jid": "me@example.org", "device": 9, "active": true, "fingerprint": "99", "trust": "undecided"]
        ]
        answers["omemo device_id"] = 42
        answers["omemo own_fingerprint"] = "ff"
        answers["omemo blind_trust"] = true
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = SecurityClient.live(env)

        let keys = await client.account(me)
        XCTAssertEqual(keys.own, OwnDevice(device: 42, fingerprint: "ff", label: "This iPhone"))
        XCTAssertEqual(keys.devices, [KeyDevice(owner: me, device: 9, fingerprint: "99", trust: .undecided)])
        XCTAssertTrue(keys.blindTrust)
        XCTAssertTrue(transport.calls("omemo", "device_label").isEmpty, "the list's label is ours")

        answers.refuse("omemo blind_trust")
        answers.refuse("omemo trust_list")
        let bare = await client.account(me)
        XCTAssertFalse(bare.blindTrust)
        XCTAssertEqual(bare.devices, [])
    }

    func testTheAccountsKeySettingsAndItsDevicesRemoved() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = SecurityClient.live(env)

        await client.setBlindTrust(me, true)
        XCTAssertEqual(transport.args("omemo", "set_blind_trust")["value"].boolValue, true)
        await client.setDeviceLabel(me, "iPad")
        XCTAssertEqual(transport.args("omemo", "set_device_label")["label"].stringValue, "iPad")

        answers["omemo wipe_own_device"] = ["ok": true, "device": 9]
        try await client.removeDevice(me, 9)
        XCTAssertEqual(transport.args("omemo", "wipe_own_device")["device"].intValue, 9)
        answers["omemo wipe_own_device"] = ["ok": false]
        let kept = await expectError { try await client.removeDevice(me, 9) }
        XCTAssertNotNil(kept)
        XCTAssertNil(kept as? XMPPError, "the backend answered; the device stayed")
        answers.refuse("omemo wipe_own_device", "item-not-found")
        let refused = await expectError { try await client.removeDevice(me, 9) }
        XCTAssertEqual(refused as? XMPPError, XMPPError(.backend, "item-not-found"))

        answers["omemo forget_inactive"] = 3
        let forgotten = try await client.forgetInactive(me)
        XCTAssertEqual(forgotten, 3)
        answers.refuse("omemo forget_inactive", "locked")
        let locked = await expectError { try await client.forgetInactive(me) }
        XCTAssertEqual(locked as? XMPPError, XMPPError(.backend, "locked"))
    }

    func testTheAcceptedCertificatesOfAnAccountOrTheApp() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["account certificates"] = [
            ["host": "example.org", "sha256": "AB", "ignore_until": 1_800_000_000, "expired": true],
            ["host": "upload.example.org", "sha256": "CD"]
        ]
        answers["setting certificates"] = [["host": "sso.example.org"]]
        let client = SecurityClient.live(env)

        let account = try await client.certificates(me)
        XCTAssertEqual(account, [
            AcceptedCertificate(host: "example.org", sha256: "AB", ignoreUntil: Date(timeIntervalSince1970: 1_800_000_000), ignoreEnded: true),
            AcceptedCertificate(host: "upload.example.org", sha256: "CD")
        ])
        let app = try await client.certificates(nil)
        XCTAssertEqual(app, [AcceptedCertificate(host: "sso.example.org")])

        try await client.untrustCertificate(me, "example.org")
        XCTAssertEqual(transport.args("account", "untrust_certificate")["host"].stringValue, "example.org")
        try await client.untrustCertificate(nil, "sso.example.org")
        XCTAssertEqual(transport.args("setting", "untrust_certificate")["host"].stringValue, "sso.example.org")

        answers.refuse("account certificates", "locked")
        let refused = await expectError { try await client.certificates(me) }
        XCTAssertEqual(refused as? XMPPError, XMPPError(.backend, "locked"))
        answers.refuse("setting untrust_certificate", "unknown")
        let untrusted = await expectError { try await client.untrustCertificate(nil, "x") }
        XCTAssertEqual(untrusted as? XMPPError, XMPPError(.backend, "unknown"))
    }

    func testTheCertificateQuestionIsThePendingOneAndEachAnswerItsFrame() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = SecurityClient.live(env)
        let questions = Collected(client.questions())
        defer { questions.stop() }
        await waitUntil { await questions.values.count == 1 }
        XCTAssertNil(questions.values.first ?? nil, "nothing asked yet")

        env.noteUntrustedCertificate(certificate())
        await waitUntil { await questions.values.last??.host == "example.org" }
        let asked = try XCTUnwrap(questions.values.last ?? nil)
        XCTAssertEqual(asked, CertificateQuestion(
            scope: .account, account: me, isTransfer: false, host: "example.org", reason: .selfSigned, sha256: "AB:CD",
            subject: "CN=example.org", issuer: "CN=Example CA", validFrom: Date(timeIntervalSince1970: 1_700_000_000),
            validUntil: Date(timeIntervalSince1970: 1_800_000_000), changed: true, previousSha256: "EF:01", exceptionEnded: true
        ))

        let stale = CertificateQuestion(host: "old.example.org", sha256: "00")
        try await client.answer(stale, .trust)
        XCTAssertTrue(transport.calls("account", "trust_certificate").isEmpty, "an older question's answer goes nowhere")

        try await client.answer(asked, .trust)
        XCTAssertEqual(transport.args("account", "trust_certificate")["sha256"].stringValue, "AB:CD")
        XCTAssertNil(env.pendingCertificate)

        env.noteUntrustedCertificate(certificate(["host": "upload.example.org"]))
        let upload = CertificateQuestion(certificate(["host": "upload.example.org"]))
        try await client.answer(upload, .ignoreErrors)
        XCTAssertEqual(transport.args("account", "ignore_certificate_errors")["host"].stringValue, "upload.example.org")
        XCTAssertEqual(transport.args("account", "ignore_certificate_errors")["sha256"].stringValue, "AB:CD", "libtacky#16: the exception names the certificate shown")

        let app = certificate(["source": "https", "host": "sso.example.org", "not_before": 0, "not_after": 0, "reason": "weird"], scope: .app)
        env.noteUntrustedCertificate(app)
        let appQuestion = CertificateQuestion(app)
        XCTAssertEqual(appQuestion.scope, .app)
        XCTAssertTrue(appQuestion.isTransfer)
        XCTAssertEqual(appQuestion.reason, .other)
        XCTAssertNil(appQuestion.validFrom)
        XCTAssertNil(appQuestion.validUntil)
        answers.refuse("setting trust_certificate", "locked")
        let refused = await expectError { try await client.answer(appQuestion, .trust) }
        XCTAssertEqual(refused as? XMPPError, XMPPError(.backend, "locked"))
        XCTAssertEqual(env.pendingCertificate?.host, "sso.example.org", "a refused answer leaves the question")
        answers.refuse("setting ignore_certificate_errors", "locked")
        let ignored = await expectError { try await client.answer(appQuestion, .ignoreErrors) }
        XCTAssertEqual(ignored as? XMPPError, XMPPError(.backend, "locked"))
        try await client.answer(appQuestion, nil)
        XCTAssertNil(env.pendingCertificate, "dismissed")
        await waitUntil { await questions.values.last == .some(nil) }
    }

    func testACaptchaIsAskedAnsweredAndForgotten() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = SecurityClient.live(env)
        let captchas = Collected(client.captchas())
        defer { captchas.stop() }
        await waitUntil { await captchas.values.count == 1 }
        await settle()
        let challenge: TackyArgs = [
            "id": "c1", "from": "Club@conference.example.org/bot", "known": true, "text": "Solve it",
            "form": ["fields": [["var": "ocr", "type": "text-single"], ["var": "pick", "type": "list-multi"]]],
            "media": ["ocr": ["data": .string(Data("png".utf8).base64EncodedString()), "type": "image/png"]]
        ]

        transport.emit("captcha", "Challenge", acc: me, ["id": "x", "from": "stranger@example.net", "known": false])
        transport.emit("captcha", "Challenge", acc: me, challenge)
        await waitUntil { await captchas.values.last??.id == "c1" }
        let question = try XCTUnwrap(captchas.values.last ?? nil)
        XCTAssertEqual(question.asker, "club@conference.example.org")
        XCTAssertEqual(question.account, me)
        XCTAssertEqual(question.text, "Solve it")
        XCTAssertEqual(question.form.fields.map(\.variable), ["ocr", "pick"])
        XCTAssertEqual(question.form.fields.first?.media, Data("png".utf8))

        try await client.answerCaptcha(question, ["ocr": ["abc"], "pick": ["a", "b"], "none": []])
        let values = transport.args("captcha", "answer")["values"]
        XCTAssertEqual(values["ocr"], "abc")
        XCTAssertEqual(values["pick"], ["a", "b"])
        XCTAssertEqual(values["none"], "")
        await waitUntil { await captchas.values.last == .some(nil) }
        try await client.answerCaptcha(question, nil)
        XCTAssertTrue(transport.calls("captcha", "cancel").isEmpty, "answered already: nothing to cancel")

        transport.emit("captcha", "Challenge", acc: me, challenge)
        await waitUntil { await captchas.values.last??.id == "c1" }
        try await client.answerCaptcha(question, nil)
        XCTAssertEqual(transport.args("captcha", "cancel")["id"].stringValue, "c1")
        await waitUntil { await captchas.values.last == .some(nil) }
    }

    func testARefusedCaptchaStaysUntilClosedAndTheRoomEndsTheRest() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = SecurityClient.live(env)
        let captchas = Collected(client.captchas())
        defer { captchas.stop() }
        await waitUntil { await captchas.values.count == 1 }
        await settle()
        func ask(_ id: String, from: String = "club@conference.example.org") async {
            transport.emit("captcha", "Challenge", acc: me, ["id": .string(id), "from": .string(from), "known": true])
            await waitUntil { await captchas.values.last??.id == id }
        }

        await ask("c1")
        let question = try XCTUnwrap(captchas.values.last ?? nil)
        answers.refuse("captcha answer", "not-acceptable")
        let refused = await expectError { try await client.answerCaptcha(question, ["ocr": ["x"]]) }
        XCTAssertEqual(refused as? XMPPError, XMPPError(.backend, "not-acceptable"))
        transport.emit("muc", "Error", acc: me, ["jid": "club@conference.example.org", "error": "not-authorized"])
        await settle()
        XCTAssertEqual(captchas.values.last??.id, "c1", "a refused answer's stays to say so")
        try await client.answerCaptcha(question, nil)
        XCTAssertTrue(transport.calls("captcha", "cancel").isEmpty, "spent: nothing to cancel")
        await waitUntil { await captchas.values.last == .some(nil) }

        await ask("c2")
        transport.emit("muc", "Error", acc: me, ["jid": "club@conference.example.org", "error": "conflict"])
        await waitUntil { await captchas.values.last == .some(nil) }
        await ask("c3")
        transport.emit("muc", "Joined", acc: me, ["jid": "club@conference.example.org", "nick": "ada"])
        await waitUntil { await captchas.values.last == .some(nil) }
        await ask("c4")
        transport.emit("muc", "Left", acc: me, ["jid": "club@conference.example.org", "nick": "ada"])
        await waitUntil { await captchas.values.last == .some(nil) }
        await ask("c5", from: "example.org")
        transport.emit("conn", "Disconnected", acc: me, ["message": "gone"])
        await waitUntil { await captchas.values.last == .some(nil) }
    }
}
