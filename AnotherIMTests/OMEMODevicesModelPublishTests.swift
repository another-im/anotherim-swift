import Combine
import XCTest
@testable import AnotherIM

/// A contact's keys page asks the backend several times as it opens (each view's attach, the pull's events): an
/// answer that says what the model already holds publishes nothing, so the page is not drawn again for it.
@MainActor
final class OMEMODevicesModelPublishTests: XCTestCase {
    nonisolated private static let account = "ann@another.im"
    nonisolated private static let peer = "maya@another.im"

    nonisolated private static func key(_ seed: Int) -> String {
        String(repeating: String(format: "%08x", seed), count: 8)
    }

    nonisolated private static func rows(_ jid: String, count: Int) -> [JSONValue] {
        (1...count).map { index in
            [
                "jid": .string(jid), "device": .number(Double(1000 + index)), "active": true, "trust": index.isMultiple(of: 2) ? "trusted" : "undecided",
                "label": .string("Device \(index)"), "fingerprint": .string(key(index)), "profiles": ["v2"], "last_active": 1_796_000_000
            ]
        }
    }

    private func env() async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let account = Self.account
        let peer = Self.peer
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            let jid = frame.args["jid"].stringValue
            if frame.token == nil {
                // `omemo pull`: the backend tells the asked events again
                guard frame.module == "omemo", frame.method == "pull" else { return }
                switch frame.args["event"].stringValue {
                case "TrustList": transport.emit("omemo", "TrustList", ["acc": .string(account), "jid": .string(jid), "trustList": .array(Self.rows(jid, count: jid == account ? 3 : 12))])
                case "Enabled": transport.emit("omemo", "Enabled", ["acc": .string(account), "jid": .string(jid), "value": true])
                case "BlindTrust": transport.emit("omemo", "BlindTrust", ["acc": .string(account), "value": true])
                default: break
                }
                return
            }
            let reply: JSONValue? = switch "\(frame.module) \(frame.method)" {
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "omemo trust_list": .array(Self.rows(jid, count: jid == account ? 3 : 12))
            case "omemo own_fingerprint": .string(Self.key(4242))
            case "omemo device_id": 1001
            case "omemo device_label": "iPhone"
            case "omemo blind_trust": true
            case "omemo is_enabled": true
            case "omemo chat_state": ["enabled": true, "explicit": false, "jid": .string(peer), "reason": "", "peer_supports": "v2", "profiles": ["v2"]]
            case "omemo mode": "auto"
            case "roster get": [["jid": .string(peer), "name": "Maya Chen", "subscription": "both"]]
            default: .null
            }
            if let token = frame.token, let reply { transport.answer(token, reply) }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        _ = try? await env.reloadAccounts()
        return (env, transport)
    }

    func testTheSameAnswerAgainPublishesNothing() async throws {
        let (env, transport) = try await env()
        let model = OMEMODevicesModel(env: env, owner: try BareJID(Self.account), peer: try BareJID(Self.peer))
        await model.attach()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.devices.count, 12)
        XCTAssertNotNil(model.chatState)

        var publishes = 0
        let watch = model.objectWillChange.sink { publishes += 1 }
        defer { watch.cancel() }
        await model.refresh()
        XCTAssertEqual(publishes, 2, "a read again says only that it is reading, and that it is done")
        publishes = 0
        transport.emit("omemo", "TrustList", ["acc": .string(Self.account), "jid": .string(Self.peer), "trustList": .array(Self.rows(Self.peer, count: 12))])
        transport.emit("omemo", "Enabled", ["acc": .string(Self.account), "jid": .string(Self.peer), "value": true])
        transport.emit("omemo", "BlindTrust", ["acc": .string(Self.account), "value": true])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(publishes, 0, "the same lists and switches told again change nothing")
        model.detach()
    }
}
