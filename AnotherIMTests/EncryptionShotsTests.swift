import SwiftUI
import XCTest
@testable import AnotherIM

private let keysAccount = "me@example.org"
private let keysPeer = "bo@example.org"
private let keysOne = "a1b2c3d4e5f60718293a4b5c6d7e8f9011223344556677889900aabbccddeeff"
private let keysTwo = "ffeeddccbbaa00998877665544332211f0e9d8c7b6a5948372615049382716a5"

private func keysTrust(_ device: Int, _ trust: String, key: String, label: String = "", active: Bool = true) -> JSONValue {
    [
        "device": .number(Double(device)), "fingerprint": .string(key), "trust": .string(trust), "label": .string(label),
        "blind": false, "active": .bool(active), "new_fingerprint": "", "profiles": ["v2", "legacy"]
    ]
}

/// A contact's keys and the QR check drawn from a fake server's answers (UIShots.swift).
@MainActor
final class EncryptionShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "EncryptionShotsTests (off)")
    }

    private func environment() async throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "omemo trust_list":
                return frame.args["jid"].stringValue == keysPeer
                    ? [
                        keysTrust(101, "trusted", key: keysOne, label: "Bo's phone"),
                        keysTrust(102, "undecided", key: keysTwo),
                        keysTrust(103, "untrusted", key: keysOne, label: "Old tablet", active: false)
                    ]
                    : [keysTrust(7, "trusted", key: keysOne, label: "This phone"), keysTrust(9, "undecided", key: keysTwo, label: "Laptop")]

            case "omemo chat_state":
                return ["jid": .string(keysPeer), "enabled": true, "explicit": false, "reason": "default", "peer_supports": "yes", "profiles": ["v2"], "legacy_jids": []]

            case "omemo own_fingerprint": return .string(keysOne)
            case "omemo device_id": return 7
            case "omemo is_enabled": return true
            case "omemo blind_trust": return false
            case "roster get": return [["jid": .string(keysPeer), "name": "Bo"]]
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }

    func testAContactsKeys() async throws {
        let env = try await environment()
        let owner = try BareJID(keysAccount)
        let peer = try BareJID(keysPeer)
        try await UIShots.shoot("encryption/keys", env: env, size: CGSize(width: 393, height: 1000)) {
            OMEMOKeysPage(env: env, owner: owner, peer: peer)
                .environment(\.isModalRoot, true)
        }
        let model = OMEMODevicesModel.shared(env: env, owner: owner, peer: peer)
        XCTAssertEqual(model.devices.count, 3)
    }

    func testTheQRCheck() async throws {
        let env = try await environment()
        let model = OMEMODevicesModel.shared(env: env, owner: try BareJID(keysAccount), peer: try BareJID(keysPeer))
        await model.attach()
        try await UIShots.shoot("encryption/verify", env: env, size: CGSize(width: 393, height: 900)) {
            OMEMOVerifyKeysPage(model: model)
        }
        model.detach()
    }
}
