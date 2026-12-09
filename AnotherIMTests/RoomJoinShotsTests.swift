import SwiftUI
import XCTest
@testable import AnotherIM

private let joinAccount = "me@example.org"
private let joinRoom = "garden@rooms.example.org"
private let joinKey = "a1b2c3d4e5f60718293a4b5c6d7e8f9011223344556677889900aabbccddeeff"
private let joinOtherKey = "ffeeddccbbaa00998877665544332211f0e9d8c7b6a5948372615049382716a5"

private func joinTrust(_ device: Int, _ trust: String, key: String = joinKey, label: String = "", blind: Bool = false, active: Bool = true) -> JSONValue {
    [
        "device": .number(Double(device)), "fingerprint": .string(key), "trust": .string(trust), "label": .string(label),
        "blind": .bool(blind), "active": .bool(active), "new_fingerprint": "", "profiles": ["v2", "legacy"]
    ]
}

/// The join sheet, a group's picture and its keys window drawn from a fake server's answers (UIShots.swift).
@MainActor
final class RoomJoinShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "RoomJoinShotsTests (off)")
    }

    private func environment() async throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(joinAccount)]
            case "account get": return ["jid": .string(joinAccount), "enabled": true]
            case "bookmarks default_nick": return "snail"

            case "muc room_info":
                return [
                    "jid": .string(joinRoom), "fetched": true, "name": "The night garden", "description": "Seeds, soil and what grows after dark",
                    "occupants": 42, "password_protected": true, "members_only": true, "archived": true
                ]

            case "muc my_nick": return "snail"
            case "muc my_role": return "moderator"
            case "muc my_affiliation": return "owner"
            case "muc get_subject": return ""
            case "muc occupants": return []
            case "omemo mode": return "auto"

            case "muc get_list":
                return [
                    ["jid": "spam@example.net", "nick": "", "role": "none", "affiliation": "outcast", "reason": "Sold seeds that never came up"],
                    ["jid": "mole@example.org", "nick": "", "role": "none", "affiliation": "outcast", "reason": ""]
                ]

            case "mucsub subscribers":
                return [
                    ["jid": "bo@example.org", "nick": "Bo", "events": ["urn:xmpp:mucsub:nodes:messages"]],
                    ["jid": "ann@example.org", "nick": "", "events": []]
                ]

            case "omemo room_status":
                return [
                    "jid": .string(joinRoom), "eligible": true, "enabled": true, "offered": true, "attention": 1,
                    "member_list": "complete", "profile": "v2", "reasons": [], "unreachable": [],
                    "members": [
                        ["jid": "bo@example.org", "keys": 2, "trusted": 1, "undecided": 1, "untrusted": 0, "compromised": 0, "attention": true, "reason": ""],
                        ["jid": "ann@example.org", "keys": 1, "trusted": 1, "undecided": 0, "untrusted": 0, "compromised": 0, "attention": false, "reason": ""]
                    ]
                ]

            case "omemo trust_list":
                return frame.args["jid"].stringValue == "bo@example.org"
                    ? [joinTrust(101, "trusted", label: "Bo's phone"), joinTrust(102, "undecided", key: joinOtherKey)]
                    : [joinTrust(201, "trusted", label: "Laptop", blind: true)]

            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }

    private func room(_ env: AppEnvironment) throws -> RoomViewModel {
        RoomViewModel(
            appEnv: env,
            owner: try BareJID(joinAccount),
            room: try BareJID(joinRoom),
            entry: ChatEntry(["jid": .string("\(joinRoom)?join"), "kind": "muc", "name": "The night garden", "autojoin": true])
        )
    }

    func testTheJoinSheet() async throws {
        let env = try await environment()
        try await UIShots.shoot("rooms/join", env: env) {
            RoomJoinSheet(initialAddress: joinRoom) { _, _ in }
        }
    }

    func testTheGroupPicture() async throws {
        let env = try await environment()
        let room = try room(env)
        try await UIShots.shoot("rooms/picture", env: env, size: CGSize(width: 393, height: 520)) {
            RoomPictureSheet(room: room)
        }
    }

    func testTheKeysWindow() async throws {
        let env = try await environment()
        let room = try room(env)
        await room.start()
        await UIShots.until { room.state.omemo?.members.count == 2 }
        try await UIShots.shoot("rooms/keys", env: env, size: CGSize(width: 393, height: 1100)) {
            RoomEncryptionScreen(room: room)
        }
    }

    func testTheBanList() async throws {
        let env = try await environment()
        let room = try room(env)
        await room.start()
        await room.loadOutcasts()
        XCTAssertEqual(room.state.outcasts?.count, 2)
        try await UIShots.shoot("rooms/banned", env: env, size: CGSize(width: 393, height: 420)) {
            RoomBanListScreen(room: room)
        }
    }

    func testTheSubscribers() async throws {
        let env = try await environment()
        let room = try room(env)
        await room.start()
        await room.loadSubscribers()
        XCTAssertEqual(room.subscribers?.count, 2)
        try await UIShots.shoot("rooms/subscribers", env: env, size: CGSize(width: 393, height: 420)) {
            RoomSubscribersScreen(room: room)
        }
    }
}
