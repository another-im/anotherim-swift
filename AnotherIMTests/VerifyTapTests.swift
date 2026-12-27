import SwiftUI
import XCTest
@testable import AnotherIM

/// The sheet's own buttons, pressed while its field has the keyboard. Over the main screen SwiftUI builds a sheet's
/// content anew when the keyboard goes down after a tap: what the answer said must outlive it.
@MainActor
final class VerifyTapTests: XCTestCase {
    private let account = "me@example.org"
    private let key = String(repeating: "aabbccdd", count: 8)

    override func setUp() async throws {
        try verifySpeaks()
    }

    func testAContactsCode() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let model = OMEMODevicesModel(env: env, owner: try BareJID(account), peer: try BareJID("ann@example.org"))
        let window = try await press("Use", in: VerifyContact(reader: VerifyCodeReader(model: model, paste: .opened()), name: "Ann"))
        defer { window.isHidden = true }
        await verifySettles { window.spoken("Try again") != nil }
        XCTAssertNil(window.spoken("Scan theirs"))
    }

    func testAnOwnDevicesCode() async throws {
        let (backend, transport) = try await makeBackend()
        let (account, key) = (account, key)
        transport.answerRequests { frame in
            [
                "sid": "s1", "device": 7, "role": "initiator", "state": frame.method == "scan" ? "cancelled" : "ready", "reason": "mismatch",
                "label": "Laptop", "fingerprint": .string(key), "own_fingerprint": .string(key), "own_device": 1, "emoji": [], "names": [],
                "uri": .string("xmpp:\(account)?verify;sid=s1;key=\(key)")
            ]
        }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(account), device: 7)
        let window = try await press("Use", in: VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), draft: VerifyOwnDraft(way: .code, paste: .opened())))
        defer { window.isHidden = true }
        await verifySettles { window.spoken("Try again") != nil }
    }

    /// over the tabs, as the app shows it: a refusal is about one comparison
    func testAnOwnDevicesRefusedCodeIsToldUntilTheNextComparison() async throws {
        let (backend, transport) = try await makeBackend()
        let (account, key) = (account, key)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            let sid = "s\(transport.calls("verify", "start").count)"
            if frame.method == "scan" {
                transport.fail(token, "BAD_URI: not a code")
            } else {
                transport.answer(token, [
                    "sid": .string(sid), "device": 7, "role": "initiator", "state": "ready", "label": "Laptop", "fingerprint": .string(key),
                    "own_fingerprint": .string(key), "own_device": 1, "emoji": [], "names": [], "uri": .string("xmpp:\(account)?verify;sid=\(sid);key=\(key)")
                ])
            }
        }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(account), device: 7)
        let refusal = "Couldn’t read that code. Use the one on your other device"
        let opened = try XCTUnwrap(verify.shown)
        let draft = VerifyOwnDraft(way: .code, paste: .opened())
        let window = try await press("Use", in: VerifyOwnDevice(verify: verify, opened: opened, draft: draft))
        defer { window.isHidden = true }
        await verifySettles { window.says(refusal) }
        XCTAssertEqual(window.fields.first?.text, "норма", "to be corrected")

        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let tabs = verifyWindow(Color.clear.modifier(OwnVerifySheetHost(verify: verify, isActive: true)).environmentObject(env))
        defer { tabs.isHidden = true }
        await verifySettles { tabs.presented?.firstPicker != nil }
        let sheet = try XCTUnwrap(tabs.presented)
        func pickCode() {
            sheet.firstPicker?.selectedSegmentIndex = 1
            sheet.firstPicker?.sendActions(for: .valueChanged)
        }
        pickCode()
        await verifySettles { sheet.spoken("Paste the code") != nil }
        XCTAssertTrue(try XCTUnwrap(sheet.spoken("Paste the code")).accessibilityActivate())
        await verifySettles { sheet.spoken("Paste the code") == nil }
        try await verify.start(try BareJID(account), device: 7)
        await verifySettles { sheet.firstPicker?.selectedSegmentIndex == 0 }
        pickCode()
        await verifySettles { sheet.spoken("Paste the code") != nil }
    }

    func testASecretChatsQuestionAndAnswer() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let chat = "ann@example.org/phone"
        for (smp, title, sent) in [("none", "Verify", "smp_start"), ("asked", "Answer", "smp_respond")] {
            let secret = try await secret(smp: smp, api: TackyAPI(backend: backend))
            let window = try await press(title, in: VerifySecretChat(secret: secret, name: "Ann"))
            defer { window.isHidden = true }
            await waitUntil { transport.last("otr", sent) != nil }
            await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<Smp>", args: .object([
                "acc": .string(account), "jid": .string(chat), "phase": "failed", "question": ""
            ]))))
            XCTAssertEqual(secret.check, .failed)
            await verifySettles { window.spoken("Try again") != nil }
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(secret.check, .failed, "\(title): the result is closed with the sheet, not with its content")
        }
    }

    /// a tap beside the field puts the keyboard away: what was typed is there after it, and the keyboard stays down
    func testWhatIsTypedOutlivesTheKeyboard() async throws {
        let (backend, transport) = try await makeBackend()
        let (account, key) = (account, key)
        transport.answerRequests { _ in
            [
                "sid": "s1", "device": 7, "role": "initiator", "state": "ready", "label": "Laptop", "fingerprint": .string(key),
                "own_fingerprint": .string(key), "own_device": 1, "emoji": [], "names": [], "uri": .string("xmpp:\(account)?verify;sid=s1;key=\(key)")
            ]
        }
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(account), device: 7)
        let opened = try XCTUnwrap(verify.shown)
        let own = VerifyOwnDraft(way: .code, paste: .opened())
        let reader = VerifyCodeReader(model: OMEMODevicesModel(env: env, owner: try BareJID(account), peer: try BareJID("ann@example.org")), paste: .opened())
        let secret = try await secret(smp: "none", api: TackyAPI(backend: backend))
        let asked = try await self.secret(smp: "asked", api: TackyAPI(backend: backend))
        let sheets = [
            AnyView(Rebuilt { VerifyOwnDevice(verify: verify, opened: opened, draft: own) }),
            AnyView(Rebuilt { VerifyContact(reader: reader, name: "Ann") }),
            AnyView(Rebuilt { VerifySecretChat(secret: secret, name: "Ann") }),
            AnyView(Rebuilt { VerifySecretChat(secret: asked, name: "Ann") })
        ]
        for ((name, count), sheet) in zip([("own", 1), ("contact", 1), ("question", 2), ("answer", 1)], sheets) {
            let window = verifyWindow(sheet.environmentObject(env))
            defer { window.isHidden = true }
            XCTAssertEqual(window.fields.count, count, name)
            for index in 0 ..< count {
                let field = window.fields[index]
                field.becomeFirstResponder()
                field.insertText("норма \(index)")
                try await Task.sleep(for: .milliseconds(500))
                XCTAssertTrue(VerifyKeyboardTap.isOnField(field), name)
                window.endEditing(true)
                try await Task.sleep(for: .milliseconds(500))
            }
            XCTAssertEqual(window.fields.map(\.text), (0 ..< count).map { "норма \($0)" }, name)
            XCTAssertFalse(window.fields.contains(where: \.isFirstResponder), name)
            XCTAssertFalse(VerifyKeyboardTap.isOnField(window.rootViewController?.view), name)
        }
    }

    /// the sheet closed: a secret is not kept
    func testASecretChatsWordsGoWithItsSheet() async throws {
        let secret = try await secret(smp: "none", api: nil)
        let draft = VerifySecretDraft.of(secret)
        draft.appeared()
        draft.appeared()
        draft.disappeared(from: secret)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertTrue(VerifySecretDraft.of(secret) === draft, "its content was only built anew")
        draft.disappeared(from: secret)
        await verifySettles { VerifySecretDraft.of(secret) !== draft }
    }

    /// at the foot of a tall window; after both keys, or the code, where they do not fit over it
    func testTheAnswersAreNeverOverWhatIsCompared() async throws {
        let (backend, transport) = try await makeBackend()
        let (account, key) = (account, key)
        transport.answerRequests { _ in
            [
                "sid": "s1", "device": 7, "role": "initiator", "state": "ready", "label": "Laptop", "fingerprint": .string(key),
                "own_fingerprint": .string(key), "own_device": 1, "emoji": [], "names": [], "uri": .string("xmpp:\(account)?verify;sid=s1;key=\(key)")
            ]
        }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(account), device: 7)
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        for (way, title, height, isHeld) in [(VerifyOwnDevice.Way.fingerprint, "They match", 852.0, true), (.fingerprint, "They match", 480, false), (.code, "Scan the code", 852, true), (.code, "Scan the code", 480, false)] {
            let window = verifyWindow(VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), draft: VerifyOwnDraft(way: way)).environmentObject(env))
            defer { window.isHidden = true }
            window.frame.size.height = height
            try await Task.sleep(for: .seconds(1))
            let button = window.spoken(title)
            XCTAssertEqual(button.map { $0.accessibilityFrame.maxY <= height } ?? false, isHeld, "\(title) \(height)")
        }
    }

    private func secret(smp: String, api: TackyAPI?) async throws -> SecretSession {
        let chat = "ann@example.org/phone"
        let secret = SecretSession(owner: try BareJID(account), entry: ChatEntry(.object(["jid": .string(chat), "kind": "secret"]))) { api }
        await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object([
            "acc": .string(account), "jid": .string(chat), "state": "encrypted", "trust": "untrusted", "fingerprint": .string(key),
            "emoji": "", "ssid": "", "ssid_bold": "", "by": "", "fingerprint_changed": false, "smp": .string(smp), "smp_question": "Which street?"
        ]))))
        return secret
    }

    private func press(_ title: String, in sheet: some View) async throws -> UIWindow {
        let window = verifyWindow(Rebuilt { sheet }.environmentObject(AppEnvironment.makeForTesting(transport: FakeTransport())))
        let field = try XCTUnwrap(window.fields.last)
        field.becomeFirstResponder()
        field.insertText("норма")
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(try XCTUnwrap(window.spoken(title)).accessibilityActivate())
        return window
    }
}

/// new content once the field is left
private struct Rebuilt<Content: View>: View {
    @State private var count = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .id(count)
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in count += 1 }
    }
}

private extension UIView {
    var fields: [UITextField] { (self as? UITextField).map { [$0] } ?? subviews.flatMap(\.fields) }
}

/// SwiftUI's buttons are no views: they are found as VoiceOver finds them
func verifySpeaks() throws {
    let symbol = try XCTUnwrap(dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), "_AXSSetAutomationEnabled"))
    unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
}

private extension UIWindow {
    /// the sheet over it
    var presented: UIView? { rootViewController?.presentedViewController?.view }
}

extension NSObject {
    @MainActor
    fileprivate func says(_ words: String) -> Bool {
        accessibilityLabel == words
            || ((accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((self as? UIView)?.subviews ?? [])).contains { $0.says(words) }
    }

    /// the button that says `label`; the sheet's title may say the same
    @MainActor
    func spoken(_ label: String) -> NSObject? {
        if accessibilityLabel == label, accessibilityTraits.contains(.button) { return self }
        let inside = (accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((self as? UIView)?.subviews ?? [])
        return inside.lazy.compactMap { $0.spoken(label) }.first
    }
}
