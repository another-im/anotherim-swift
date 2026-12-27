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
        let window = try await press("Use", in: VerifyContact(reader: VerifyCodeReader(model: model), name: "Ann", pastes: true))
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
        let window = try await press("Use", in: VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), way: .code, pastes: true))
        defer { window.isHidden = true }
        await verifySettles { window.spoken("Try again") != nil }
    }

    func testASecretChatsQuestionAndAnswer() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        let chat = "ann@example.org/phone"
        for (smp, title, sent) in [("none", "Verify", "smp_start"), ("asked", "Answer", "smp_respond")] {
            let secret = SecretSession(owner: try BareJID(account), entry: ChatEntry(.object(["jid": .string(chat), "kind": "secret"]))) { TackyAPI(backend: backend) }
            await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object([
                "acc": .string(account), "jid": .string(chat), "state": "encrypted", "trust": "untrusted", "fingerprint": .string(key),
                "emoji": "", "ssid": "", "ssid_bold": "", "by": "", "fingerprint_changed": false, "smp": .string(smp), "smp_question": "Which street?"
            ]))))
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

    /// they match: at the foot of a tall window; after both keys where they do not fit over it
    func testTheAnswersToAComparisonAreNeverOverIt() async throws {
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
        for (height, isHeld) in [(852.0, true), (480.0, false)] {
            let window = verifyWindow(VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), way: .fingerprint).environmentObject(env))
            defer { window.isHidden = true }
            window.frame.size.height = height
            try await Task.sleep(for: .seconds(1))
            let button = window.spoken("They match")
            XCTAssertEqual(button.map { $0.accessibilityFrame.maxY <= height } ?? false, isHeld, "\(height)")
        }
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

extension NSObject {
    /// the button that says `label`; the sheet's title may say the same
    @MainActor
    func spoken(_ label: String) -> NSObject? {
        if accessibilityLabel == label, accessibilityTraits.contains(.button) { return self }
        let inside = (accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((self as? UIView)?.subviews ?? [])
        return inside.lazy.compactMap { $0.spoken(label) }.first
    }
}
