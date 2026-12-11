import SwiftUI
import XCTest
@testable import AnotherIM

/// A room's hats drawn from a fake server's answers (UIShots.swift).
@MainActor
final class RoomHatsShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "RoomHatsShotsTests (off)")
    }

    func testTheHats() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "muc hats":
                return [
                    ["uri": "urn:uuid:1", "title": "Gardeners", "hue": 130],
                    ["uri": "urn:uuid:2", "title": "Night shift", "hue": 280],
                    ["uri": "urn:uuid:3", "title": "Seed bank"]
                ]

            case "muc assigned_hats":
                return [
                    ["uri": "urn:uuid:1", "title": "Gardeners", "jid": "ann@example.org"],
                    ["uri": "urn:uuid:1", "title": "Gardeners", "jid": "a.very.long.address.of.someone@conference.subdomain.example.org"],
                    ["uri": "urn:uuid:2", "title": "Night shift", "jid": "bo@example.org"]
                ]

            case "color of":
                return ["angle": 40]

            default:
                return .null
            }
        }
        let owner = try BareJID("me@example.org")
        let model = RoomHatsModel(owner: owner, room: "garden@rooms.example.org", api: { try? env.api() })
        await model.load()
        XCTAssertEqual(model.hats?.count, 3)
        XCTAssertEqual(model.wearers(of: try XCTUnwrap(model.hats?.first)).count, 2)
        try await UIShots.shoot("rooms/hats", env: env) { RoomHatsSheet(model: model) }
        let draft = HatDraft(uri: "urn:uuid:2", title: "Night shift", angle: 280, isNew: false)
        try await UIShots.shoot("rooms/hat-edit", env: env) {
            RoomHatEditSheet(draft: draft, autoAngle: 40) { _, _ in nil }
        }
    }
}
