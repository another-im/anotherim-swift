import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt keys pages drawn from fake keys (`RebuildShotsCase`): a contact's keys, one verified, one waiting, one
/// that changed its key and one inactive; the QR check; the account's own devices.
final class EncryptionShotsTests: RebuildShotsCase {
    override var area: String { "encryption" }

    nonisolated private static let account = "ann@another.im"
    nonisolated private static let peer = "maya@another.im"

    nonisolated private static func key(_ seed: String) -> String {
        String(repeating: seed, count: 64 / seed.count)
    }

    nonisolated private static let peerKeys: [JSONValue] = [
        [
            "jid": .string(peer), "device": 11_203, "active": true, "trust": "trusted", "verified": true, "label": "iPhone",
            "fingerprint": .string(key("3fa29c10")), "profiles": ["v2"], "last_active": 1_796_000_000
        ],
        [
            "jid": .string(peer), "device": 50_871, "active": true, "trust": "undecided", "label": "Gajim",
            "fingerprint": .string(key("b71e04d2")), "profiles": ["legacy"], "last_active": 1_795_900_000
        ],
        [
            "jid": .string(peer), "device": 7_764, "active": true, "trust": "compromised", "label": "Conversations",
            "fingerprint": .string(key("0c9d55aa")), "new_fingerprint": .string(key("e4417b3c")), "profiles": ["v2", "legacy"]
        ],
        ["jid": .string(peer), "device": 301, "active": false, "trust": "trusted", "fingerprint": .string(key("9a0b1c2d"))]
    ]

    nonisolated private static let ownKeys: [JSONValue] = [
        ["jid": .string(account), "device": 4242, "active": true, "trust": "trusted", "label": "Mac", "fingerprint": .string(key("55aa66bb"))],
        ["jid": .string(account), "device": 777, "active": true, "trust": "undecided", "label": "iPad", "fingerprint": .string(key("1234abcd"))]
    ]

    private func env() async throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(Self.account)]
            case "account get": return ["jid": .string(Self.account), "enabled": true]
            case "omemo trust_list": return .array(frame.args["jid"].stringValue == Self.account ? Self.ownKeys : Self.peerKeys)
            case "omemo own_fingerprint": return .string(Self.key("c0ffee42"))
            case "omemo device_id": return 9001
            case "omemo device_label": return "iPhone 17"
            case "omemo blind_trust": return true
            case "omemo is_enabled": return true
            case "omemo chat_state": return ["enabled": true, "explicit": false, "jid": .string(Self.peer), "reason": "", "peer_supports": "v2", "profiles": ["v2"]]
            case "roster get": return [["jid": .string(Self.peer), "name": "Maya Chen", "subscription": "both"]]
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        _ = try? await env.reloadAccounts()
        return env
    }

    func testContactKeys() async throws {
        let env = try await env()
        let owner = try BareJID(Self.account)
        let peer = try BareJID(Self.peer)
        try await shootAllAwaiting("contact-keys", env: env, height: 1500) {
            NavigationStack { OMEMOKeysScreen(env: env, owner: owner, peer: peer) }
        }
        let model = OMEMODevicesModel.shared(env: env, owner: owner, peer: peer)
        try await shootAllAwaiting("verify", env: env, large: false, height: 1100) {
            NavigationStack { OMEMOVerifyKeysScreen(model: model) }
        }
    }

    func testOwnDevices() async throws {
        let env = try await env()
        let owner = try BareJID(Self.account)
        try await shootAllAwaiting("own-devices", env: env, height: 1300) {
            NavigationStack {
                Form { OMEMOOwnDevicesView(env: env, owner: owner) }
                    .kitPageChrome("Verify my devices")
            }
        }
    }
}
