import SwiftUI
import XCTest
@testable import AnotherIM

/// A secret chat's verification sheet: what each answer asks of libtacky, and that no result outlives its key.
@MainActor
final class VerifySecretChatTests: XCTestCase {
    nonisolated private static let account = "me@example.org"
    nonisolated private static let chat = "ann@example.org/phone"
    nonisolated private static let key = String(repeating: "aabbccdd", count: 8)
    nonisolated private static let otherKey = String(repeating: "deadbeef", count: 8)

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
        let sheet = VerifySecretChat(secret: secret, name: "Ann", draft: VerifySecretDraft(way: .fingerprints))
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
        XCTAssertFalse(secret.isMatched, "a refused key is not verified")
        XCTAssertNil(sheet.outcome)
    }

    private func said(_ extra: TackyArgs) -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object(state(extra))))
    }

    func testASecretChatsMatchGoesWithTheKey() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let secret = try await secret(api: TackyAPI(backend: backend))
        let sheet = VerifySecretChat(secret: secret, name: "Ann", draft: VerifySecretDraft(way: .fingerprints))
        sheet.actions[0].run()
        await verifySettles { secret.isMatched }
        XCTAssertNil(sheet.outcome, "not before libtacky trusts it")
        await secret.handle(said(["trust": "manual"]))
        XCTAssertEqual(sheet.outcome, VerifyOutcome(kind: .verified, title: "Verified"))
        XCTAssertEqual(sheet.actions.map(\.title), ["Mark as not verified"])

        await secret.handle(said(["fingerprint": .string(Self.otherKey), "fingerprint_changed": true]))
        XCTAssertNil(sheet.outcome)
        XCTAssertEqual(sheet.actions.map(\.title), ["They match", "Keep unverified"])
        // the first key again, trusted, and still held
        await secret.handle(said(["trust": "manual", "fingerprint_changed": true]))
        XCTAssertEqual(secret.phase, .keyChanged)
        XCTAssertNil(sheet.outcome)
        XCTAssertEqual(sheet.actions.map(\.title), ["They match", "Keep unverified"])
        await secret.handle(said(["trust": "manual"]))
        XCTAssertNil(sheet.outcome, "the match was about the session before")

        // held again under the same key, with nothing said of the one between
        try await secret.mark(Self.key, verified: true)
        XCTAssertNotNil(sheet.outcome)
        await secret.handle(said(["trust": "manual", "fingerprint_changed": true]))
        XCTAssertNil(sheet.outcome)
        XCTAssertFalse(secret.isMatched)
    }

    func testASecretChatsHeldKeyIsMatchedAndThenVerified() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let secret = try await secret(["fingerprint_changed": true], api: TackyAPI(backend: backend))
        let sheet = VerifySecretChat(secret: secret, name: "Ann")
        sheet.actions[0].run()
        await verifySettles { secret.isMatched }
        XCTAssertNil(sheet.outcome, "held until libtacky says otherwise")
        await secret.handle(said(["trust": "manual"]))
        XCTAssertEqual(sheet.outcome?.kind, .verified)
        try await secret.mark(Self.key, verified: false)
        XCTAssertNil(sheet.outcome)
    }

    func testASecretChatsAnswersGoWithTheKey() async throws {
        for phase in ["succeeded", "failed", "aborted"] {
            let secret = try await secret()
            let sheet = VerifySecretChat(secret: secret, name: "Ann")
            let trust: JSONValue = phase == "succeeded" ? "smp" : "untrusted"
            await secret.handle(smp(phase))
            await secret.handle(said(["trust": trust]))
            XCTAssertNotNil(sheet.outcome)
            XCTAssertEqual(sheet.actions.map(\.title), phase == "succeeded" ? ["Mark as not verified"] : ["Try again"])
            let fingerprints = VerifySecretChat(secret: secret, name: "Ann", draft: VerifySecretDraft(way: .fingerprints))
            XCTAssertNil(fingerprints.outcome, "the keys are there to compare")
            XCTAssertEqual(fingerprints.actions.map(\.title), phase == "succeeded" ? ["Mark as not verified"] : ["They match"])

            await secret.handle(said(["trust": trust, "fingerprint": .string(Self.otherKey)]))
            XCTAssertEqual(secret.check, .none)
            XCTAssertNil(sheet.outcome)
        }
    }

    func testAQuestionFailedOnAHeldKeyIsStillTold() async throws {
        let secret = try await secret(["fingerprint_changed": true])
        let sheet = VerifySecretChat(secret: secret, name: "Ann", draft: VerifySecretDraft(way: .question))
        await secret.handle(smp("failed"))
        await secret.handle(said(["fingerprint_changed": true]))
        XCTAssertEqual(sheet.outcome?.kind, .failed)
        await secret.handle(smp("succeeded"))
        XCTAssertNil(sheet.outcome, "a success never covers the hold")
        await secret.handle(said(["trust": "smp"]))
        XCTAssertEqual(sheet.outcome?.kind, .verified)
    }

    func testAQuestionAndAnAnswerAreSentFromTheSheet() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let secret = try await secret(api: TackyAPI(backend: backend))
        let draft = VerifySecretDraft(answer: " duck ")
        let work = draft.work
        let sheet = VerifySecretChat(secret: secret, name: "Ann", draft: draft)
        XCTAssertEqual(sheet.actions.first?.isEnabled, true)
        sheet.actions[0].run()
        XCTAssertTrue(work.isBusy)
        sheet.actions[0].run()
        await verifySettles { !work.isBusy }
        XCTAssertEqual(transport.calls("otr", "smp_start").map(\.args), [args(["secret": "duck"])])

        await secret.handle(smp("asked", question: "Which street?"))
        sheet.actions[0].run()
        await verifySettles { !work.isBusy }
        XCTAssertEqual(transport.calls("otr", "smp_respond").map(\.args), [args(["secret": "duck"])])
        XCTAssertNil(transport.last("otr", "verify"))
    }

    // MARK: On screen

    /// the installed sheet draws the held key with its buttons, whichever way it was on
    func testAHeldKeyTakesTheSheetToTheFingerprints() async throws {
        let secret = try await secret()
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let window = verifyWindow(VerifySecretChat(secret: secret, name: "Ann").environmentObject(env))
        defer { window.isHidden = true }
        XCTAssertEqual(window.firstPicker?.selectedSegmentIndex, 0)
        await secret.handle(smp("failed"))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(window.firstPicker, "the ways stay over a result")
        await secret.handle(said(["fingerprint": .string(Self.otherKey), "fingerprint_changed": true]))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(window.firstPicker?.selectedSegmentIndex, 1)
    }

    func testASecretChatThatEndedAnswersNothing() async throws {
        let secret = try await secret(["state": "finished", "by": "peer"])
        XCTAssertTrue(VerifySecretChat(secret: secret, name: "Ann").actions.isEmpty)
    }
}

@MainActor
func verifySettles(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
    for _ in 0 ..< 500 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(condition(), file: file, line: line)
}

/// `view` on screen, to be hidden after
@MainActor
func verifyWindow(_ view: some View) -> UIWindow {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    window.rootViewController = UIHostingController(rootView: view)
    window.makeKeyAndVisible()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    return window
}

extension UIView {
    var firstField: UITextField? { first(UITextField.self) }
    var firstPicker: UISegmentedControl? { first(UISegmentedControl.self) }

    private func first<View: UIView>(_ type: View.Type) -> View? {
        self as? View ?? subviews.lazy.compactMap { $0.first(type) }.first
    }
}
