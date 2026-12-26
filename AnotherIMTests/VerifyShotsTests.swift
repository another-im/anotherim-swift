import SwiftUI
import XCTest
@testable import AnotherIM

/// The verification sheet's cases, ways and outcomes drawn into PNGs, for the eye: light, dark, the largest text, and
/// the Mac's sheet. Only with VERIFY_SHOTS_DIR set (TEST_RUNNER_VERIFY_SHOTS_DIR for xcodebuild).
@MainActor
final class VerifyShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private let account = "me@example.org"
    private let key = "a41c9e0753bd6f2018c4d7a90e3b5f61c28d44709ab3e15c7d02b6f83a9e0c47"
    private let ownKey = "5d20f3b19c07e8a46b91d3520fae7c842e6810bd93f5a7c01b4d6e2f80957ac3"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["VERIFY_SHOTS_DIR"], "no VERIFY_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["VERIFY_SHOTS_DIR"] == nil ? XCTestSuite(name: "VerifyShotsTests (off)") : super.defaultTestSuite
    }

    func testAnOwnDevice() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        func sheet(_ state: String, _ way: VerifyOwnDevice.Way = .emoji, _ extra: TackyArgs = [:]) async throws -> some View {
            let known: TackyArgs = [
                "sid": "s1", "device": 31077, "role": "initiator", "state": .string(state), "reason": "", "label": "Laptop", "fingerprint": .string(key),
                "own_fingerprint": .string(ownKey), "own_device": 1, "emoji": ["🐱", "🔑", "🌵", "🚲", "🎈", "🍋", "⚓️", "🌙"],
                "names": ["cat", "key", "cactus", "bicycle", "balloon", "lemon", "anchor", "moon"], "uri": .string("xmpp:\(account)?verify;sid=s1;key=\(ownKey)"),
                "by": "", "resource": "", "confirmed": false, "peer_confirmed": false, "mutual": false
            ]
            let session = JSONValue.object(known.merging(extra) { $1 })
            let (backend, transport) = try await makeBackend()
            transport.answerRequests { _ in session }
            let verify = OwnVerify(api: { TackyAPI(backend: backend) })
            try await verify.start(try BareJID(account), device: 31077)
            return VerifyOwnDevice(verify: verify, opened: try XCTUnwrap(verify.shown), way: way).environmentObject(env)
        }
        try await shoot("own-emoji", sheet("ready"))
        try await shoot("own-code", sheet("ready", .code))
        try await shoot("own-fingerprint", sheet("ready", .fingerprint))
        try await shoot("own-waiting", sheet("waiting"))
        try await shoot("own-confirmed", sheet("ready", .emoji, ["confirmed": true]))
        try await shoot("own-done", sheet("done", .emoji, ["mutual": true]))
        try await shoot("own-failed", sheet("cancelled", .emoji, ["reason": "mismatch"]))
    }

    func testAContact() async throws {
        let transport = FakeTransport()
        let own = ownKey
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": ["me@example.org"]
            case "account get": ["jid": "me@example.org", "enabled": true]
            case "omemo device_id": 55201
            case "omemo own_fingerprint": .string(own)
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = OMEMODevicesModel(env: env, owner: try BareJID(account), peer: try BareJID("marie@example.org"))
        await model.refresh()
        for (name, result) in [("code", nil), ("done", OMEMOCodeResult.verified(1)), ("failed", .noMatch), ("key-changed", .keyChanged)] {
            try shoot("contact-\(name)", VerifyContact(model: model, name: "Marie Kask", reader: VerifyCodeReader(model: model, result: result)).environmentObject(env))
        }
    }

    func testASecretChat() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let print = String(key.prefix(40))
        func sheet(_ extra: TackyArgs = [:], smp: String? = nil, way: VerifySecretChat.Way? = nil, matched: Bool = false) async throws -> some View {
            let chat = "marie@example.org/phone"
            let known: TackyArgs = [
                "acc": .string(account), "jid": .string(chat), "state": "encrypted", "trust": "untrusted", "fingerprint": .string(print),
                "emoji": "", "ssid": "", "ssid_bold": "", "by": "", "fingerprint_changed": false, "smp": "none", "smp_question": ""
            ]
            let (backend, transport) = try await makeBackend()
            transport.answerRequests { _ in "" }
            let api = TackyAPI(backend: backend)
            let secret = SecretSession(owner: try BareJID(account), entry: ChatEntry(.object(["jid": .string(chat), "kind": "secret"])), api: { api })
            await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<State>", args: .object(known.merging(extra) { $1 }))))
            if let smp {
                await secret.handle(XMPPEvent(TackyEvent(module: "otr", name: "<Smp>", args: [
                    "acc": .string(account), "jid": .string(chat), "phase": .string(smp), "question": "Where did we meet?"
                ])))
            }
            if matched { try await secret.mark(print, verified: true) }
            return VerifySecretChat(secret: secret, name: "Marie Kask", way: way, ownKey: String(ownKey.prefix(40))).environmentObject(env)
        }
        try await shoot("secret-question", sheet())
        try await shoot("secret-asked", sheet(smp: "asked"))
        try await shoot("secret-running", sheet(smp: "progress"))
        try await shoot("secret-done", sheet(["trust": "smp"], smp: "succeeded"))
        try await shoot("secret-failed", sheet(smp: "failed"))
        try await shoot("secret-fingerprints", sheet(way: .fingerprints))
        try await shoot("secret-fingerprints-done", sheet(["trust": "manual"], way: .fingerprints, matched: true))
        try await shoot("secret-key-changed", sheet(["fingerprint_changed": true]))
    }

    func testTheCamera() throws {
        try shoot("scan", NavigationStack(path: .constant([1])) {
            Color.clear.navigationDestination(for: Int.self) { _ in VerifyScanPage { _ in } }
        })
    }

    private func shoot(_ name: String, _ view: some View) throws {
        try draw("\(name)-light", view, style: .light)
        try draw("\(name)-dark", view.environment(\.appAccent, .pink), style: .dark)
        try draw("\(name)-largest", view.dynamicTypeSize(.accessibility5), style: .light, size: CGSize(width: 393, height: 2200))
        try draw("\(name)-small", view.dynamicTypeSize(.xxxLarge), style: .light, size: CGSize(width: 375, height: 667))
        try draw("\(name)-low", view, style: .light, size: CGSize(width: 852, height: 393))
    }

    private func draw(_ name: String, _ view: some View, style: UIUserInterfaceStyle, size: CGSize = CGSize(width: 393, height: 852)) throws {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = style
        host.traitOverrides.verticalSizeClass = size.height < 500 ? .compact : .regular
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
