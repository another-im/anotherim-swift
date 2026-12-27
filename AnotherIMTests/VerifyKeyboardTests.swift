import Combine
import SwiftUI
import XCTest
@testable import AnotherIM

/// Every field of the verification sheet, typed in: above the keyboard and under no button, on a small window too.
@MainActor
final class VerifyKeyboardTests: XCTestCase {
    private let account = "me@example.org"
    private let key = String(repeating: "aabbccdd", count: 8)
    private var keyboardTop = CGFloat.infinity

    override func setUp() async throws {
        try verifySpeaks()
    }

    func testAnOwnDevicesCode() async throws {
        let (backend, transport) = try await makeBackend()
        let session: JSONValue = [
            "sid": "s1", "device": 7, "role": "initiator", "state": "ready", "label": "Laptop", "fingerprint": .string(key),
            "own_fingerprint": .string(key), "own_device": 1, "emoji": [], "names": [], "uri": .string("xmpp:\(account)?verify;sid=s1;key=\(key)")
        ]
        transport.answerRequests { _ in session }
        let verify = OwnVerify(api: { TackyAPI(backend: backend) })
        try await verify.start(try BareJID(account), device: 7)
        let draft = VerifyOwnDraft(way: .code)
        try await checkFields(1, VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), draft: draft), opening: "Paste the code", last: "Scan the code") {
            draft.work.run(error: { _ in "Couldn’t read that code. Use the one on your other device" }, { throw CancellationError() })
        }
    }

    func testAContactsCode() async throws {
        let transport = FakeTransport()
        let (account, key) = (account, key)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "omemo device_id": 55201
            case "omemo own_fingerprint": .string(key)
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = OMEMODevicesModel(env: env, owner: try BareJID(account), peer: try BareJID("ann@example.org"))
        await model.refresh()
        try await checkFields(1, VerifyContact(reader: VerifyCodeReader(model: model), name: "Ann"), opening: "Paste the code", last: "Scan theirs")
    }

    func testASecretChatsQuestionAndAnswer() async throws {
        let chat = "ann@example.org/phone"
        for (smp, fields) in [("none", 2), ("asked", 1)] {
            let secret = SecretSession(owner: try BareJID(account), entry: ChatEntry(.object(["jid": .string(chat), "kind": "secret"])), api: { nil })
            await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object([
                "acc": .string(account), "jid": .string(chat), "state": "encrypted", "trust": "untrusted", "fingerprint": .string(key),
                "emoji": "", "ssid": "", "ssid_bold": "", "by": "", "fingerprint_changed": false, "smp": .string(smp), "smp_question": "Which street?"
            ]))))
            try await checkFields(fields, VerifySecretChat(secret: secret, name: "Ann"))
        }
    }

    private func checkFields(_ count: Int, _ sheet: some View, opening button: String? = nil, last: String? = nil, refusing: (() -> Void)? = nil) async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let heard = NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification).sink { [weak self] note in
            self?.keyboardTop = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY ?? .infinity
        }
        defer { heard.cancel() }
        // over the keys' own window, as a contact's opens
        let window = verifyWindow(Color.clear.sharedSheet(isPresented: .constant(true)) {
            Color.clear.sharedSheet(isPresented: .constant(true)) { sheet.environmentObject(env) }
        })
        defer { window.isHidden = true }
        window.frame = window.windowScene?.screen.bounds ?? window.frame
        try await Task.sleep(for: .seconds(2))
        // a fresh simulator asks about notifications, and nothing makes room for a keyboard under that
        try XCTSkipIf(window.windowScene?.activationState != .foregroundActive, "the app is not in front")
        let page = try XCTUnwrap(window.rootViewController?.presentedViewController?.presentedViewController?.view)
        if let button {
            XCTAssertTrue(page.fields.isEmpty)
            XCTAssertTrue(try XCTUnwrap(page.spoken(button)).accessibilityActivate())
            await verifySettles { page.fields.first?.isFirstResponder == true }
        }
        XCTAssertEqual(page.fields.count, count)
        for index in 0 ..< count {
            if button == nil { page.fields[index].becomeFirstResponder() }
            try await Task.sleep(for: .seconds(1.5))
            if let refusing {
                refusing()
                try await Task.sleep(for: .seconds(1.5))
            }
            let row = try XCTUnwrap(page.fields.first(where: \.isFirstResponder)?.above(UICollectionViewCell.self))
            let frame = row.convert(row.bounds, to: window)
            XCTAssertLessThanOrEqual(frame.maxY, keyboardTop, "above the keyboard")
            // the bars, the pinned buttons and the keyboard are the list's insets
            let list = try XCTUnwrap(row.above(UICollectionView.self))
            let seen = list.convert(list.bounds.inset(by: list.adjustedContentInset), to: window)
            XCTAssertTrue(seen.contains(frame), "\(frame) is not all in \(seen)")
            if let last {
                let button = try XCTUnwrap(page.spoken(last))
                XCTAssertLessThanOrEqual(button.accessibilityFrame.maxY, keyboardTop - SharedStyle.Space.x12 + 1, "off the keyboard")
            }
        }
        window.endEditing(true)
    }
}

private extension UIView {
    var fields: [UITextField] { (self as? UITextField).map { [$0] } ?? subviews.flatMap(\.fields) }

    func above<View: UIView>(_ type: View.Type) -> View? {
        superview as? View ?? superview?.above(type)
    }
}
