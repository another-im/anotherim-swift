@testable import AnotherIM
import SwiftfulRouting
import SwiftUI
import XCTest

/// the other side of a secret chat gone: ended by them, or their device offline
@MainActor
final class SecretPeerLeftTests: XCTestCase {
    private let me = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    nonisolated private static let chat = "ann@example.org/Phone"
    nonisolated private static let online: JSONValue = ["Phone": ["show": "available"]]
    nonisolated private static let elsewhere: JSONValue = ["Laptop": ["show": "available"]]

    private func entry(_ subscription: String = "both") -> ChatEntry {
        ChatEntry([
            "jid": .string(Self.chat), "peer": "ann@example.org", "kind": "secret", "name": "Ann", "otr_state": "encrypted", "otr_trust": "smp",
            "subscription": .string(subscription)
        ])
    }

    nonisolated private static func state(_ state: String, by: String = "") -> TackyArgs {
        [
            "acc": "me@example.org", "jid": .string(chat), "state": .string(state), "trust": "smp", "fingerprint": "AAAA", "emoji": "", "ssid": "",
            "ssid_bold": "", "by": .string(by), "fingerprint_changed": false, "smp": "none", "smp_question": ""
        ]
    }

    private func started(_ subscription: String = "both", there: JSONValue) async throws -> (SecretSession, Devices) {
        let (runtime, transport) = try await makeRuntime()
        let devices = Devices(there)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "otr state": .object(Self.state("encrypted"))
            case "presence resources": devices.value
            default: ""
            }
        }
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        let me = me
        await waitUntil { await runtime.state(for: me) == .ready }
        let api = await runtime.api
        let secret = SecretSession(owner: me, entry: entry(subscription), api: { api })
        await secret.start(runtime: runtime)
        devices.transport = transport
        devices.runtime = runtime
        return (secret, devices)
    }

    func testTheirDeviceGoesAndComesBack() async throws {
        let (secret, devices) = try await started("none", there: Self.online)
        XCTAssertFalse(secret.isAway)
        XCTAssertFalse(SecretChatStrip.isShown(secret))

        devices.value = Self.elsewhere
        devices.transport?.emit("presence", "Changed", ["acc": "me@example.org", "jid": .string(Self.chat)])
        await waitUntil { await secret.isAway }
        XCTAssertTrue(SecretChatStrip.isShown(secret))
        XCTAssertTrue(secret.takesWords, "the session may live on: it is not said to have ended")
        XCTAssertFalse(secret.canWrite)

        devices.value = Self.online
        devices.transport?.emit("presence", "Changed", ["acc": "me@example.org", "jid": .string(Self.chat)])
        await waitUntil { await !secret.isAway }
        XCTAssertTrue(secret.canWrite)
        secret.stop()
    }

    func testTheFieldIsClosedWhileTheyAreOfflineAndComesBackWithTheDraft() async throws {
        let transport = FakeTransport()
        let devices = Devices(Self.online)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": ["me@example.org"]
            case "otr state": .object(Self.state("encrypted"))
            case "presence resources": devices.value
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        let model = try XCTUnwrap(ChatViewModel(appEnv: env, owner: me, privateChat: entry()))
        let window = verifyWindow(
            RouterView { _ in ChatScreen(viewModel: model) }
                .environmentObject(env)
                .environmentObject(env.avatars)
                .modifier(TextScaleBody())
        )
        defer { window.isHidden = true }
        await verifySettles { model.canSend && window.field != nil }
        model.setDraftText("норма съе")
        await verifySettles { window.field?.text == "норма съе" }

        devices.value = Self.elsewhere
        transport.emit("presence", "Changed", ["acc": "me@example.org", "jid": .string(Self.chat)])
        await verifySettles { !model.canSend && window.field == nil }
        XCTAssertTrue(window.says("Ann went offline"))
        XCTAssertTrue(window.says("Nothing can be sent until Ann is back online"))
        XCTAssertFalse(window.says("Start again"), "it has not ended")

        devices.value = Self.online
        transport.emit("presence", "Changed", ["acc": "me@example.org", "jid": .string(Self.chat)])
        await verifySettles { model.canSend && window.field?.text == "норма съе" }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(window.field?.isFirstResponder ?? true, "back without the keyboard")
        XCTAssertFalse(window.says("Ann went offline"))
    }

    func testOpenedAfterTheyLeft() async throws {
        let (secret, _) = try await started(there: Self.elsewhere)
        XCTAssertTrue(secret.isAway)
        secret.stop()
    }

    func testNothingIsClaimedOfADeviceNobodyTellsOf() async throws {
        let (secret, devices) = try await started("none", there: Self.elsewhere)
        XCTAssertFalse(secret.isAway)
        devices.transport?.emit("presence", "Changed", ["acc": "me@example.org", "jid": "ann@example.org/Laptop"])
        await settle()
        XCTAssertFalse(secret.isAway)
        secret.stop()
    }

    func testOurOwnConnectionLostSaysNothingOfThem() async throws {
        let (secret, devices) = try await started(there: Self.elsewhere)
        XCTAssertTrue(secret.isAway)
        devices.value = .object([:])
        devices.transport?.emit("presence", "Changed", ["acc": "me@example.org", "jid": "", "action": "clear"])
        await waitUntil { await !secret.isAway }
        secret.stop()
    }

    func testEndedByThemIsSaidUnderTheHeader() async throws {
        let (secret, devices) = try await started(there: Self.online)
        devices.transport?.emit("otr", "State", Self.state("finished", by: "peer"))
        await waitUntil { await secret.phase == .finished(byPeer: true) }
        XCTAssertTrue(SecretChatStrip.isShown(secret))
        let window = verifyWindow(SecretChatStrip(secret: secret, name: "Ann") { _ in })
        defer { window.isHidden = true }
        XCTAssertTrue(window.says("Ann ended the secret chat"))

        devices.transport?.emit("otr", "State", Self.state("finished", by: "us"))
        await waitUntil { await secret.phase == .finished(byPeer: false) }
        XCTAssertFalse(SecretChatStrip.isShown(secret))
        secret.stop()
    }

    override func setUp() async throws {
        let symbol = try XCTUnwrap(dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), "_AXSSetAutomationEnabled"))
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
    }
}

final class Devices: @unchecked Sendable {
    private let lock = NSLock()
    private var held: JSONValue
    var transport: FakeTransport?
    var runtime: XMPPRuntime?

    init(_ value: JSONValue) {
        held = value
    }

    var value: JSONValue {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}

private extension NSObject {
    @MainActor
    func says(_ text: String) -> Bool {
        if accessibilityLabel == text { return true }
        let inside = (accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((self as? UIView)?.subviews ?? [])
        return inside.contains { $0.says(text) }
    }
}

private extension UIView {
    var field: ComposerTextView? {
        if let field = self as? ComposerTextView { return field }
        for view in subviews {
            if let found = view.field { return found }
        }
        return nil
    }
}
