import SwiftUI
import XCTest
@testable import AnotherIM

private let netAccount = "shots@example.org"
private let netTelegram = "telegram.example.org"
private let netPhone = "sip.example.org"
private let netFeatures: [JSONValue] = ["jabber:iq:register", "jabber:iq:gateway", "http://jabber.org/protocol/commands"]

private let netServices: JSONValue = [
    ["jid": .string(netTelegram), "name": "Telegram", "identities": [["category": "gateway", "type": "telegram", "name": "Telegram"]], "features": .array(netFeatures)],
    ["jid": "matrix.example.org", "identities": [["category": "gateway", "type": "matrix", "name": ""]], "features": []],
    ["jid": .string(netPhone), "identities": [["category": "gateway", "type": "sip", "name": "Calls and SMS"]], "features": ["jabber:iq:register"]]
]

private let netLinkForm: JSONValue = [
    "registered": false,
    "instructions": "Enter the phone number of your account, with the country code",
    "form": [
        "fields": [
            ["var": "FORM_TYPE", "type": "hidden", "value": ["jabber:iq:register"]],
            ["var": "phone", "type": "text-single", "label": "Phone number", "required": true, "value": []],
            ["var": "remember", "type": "boolean", "label": "Keep me signed in", "value": ["1"]]
        ]
    ]
]

private let netCommandStage: JSONValue = [
    "status": "executing", "sessionid": "s1", "actions": ["next", "prev"], "default": "next",
    "notes": [["type": "info", "text": "Chats you archive there stay hidden here"]],
    "form": [
        "instructions": "Which chats the gateway brings over",
        "fields": [
            ["var": "groups", "type": "boolean", "label": "Groups", "value": ["1"]],
            ["var": "channels", "type": "boolean", "label": "Channels", "value": ["0"]],
            ["var": "nick", "type": "text-single", "label": "Name shown there", "value": ["snail"]]
        ]
    ]
]

/// An account's networks, a gateway's page, its link and command sheets and Add Contact drawn from a fake
/// server's answers (UIShots.swift).
@MainActor
final class NetworksShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "NetworksShotsTests (off)")
    }

    private func environment() async throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(netAccount)]
            case "account get": return ["jid": .string(netAccount), "enabled": true]
            case "search services": return netServices
            case "gateway registration": return frame.args["jid"].stringValue == netTelegram ? ["registered": true] : netLinkForm
            case "gateway translate": return .string("durov@\(netTelegram)")
            case "adhoc list": return [["node": "settings", "name": "Settings", "jid": .string(netTelegram)], ["node": "sessions", "name": "Active sessions", "jid": .string(netTelegram)]]
            case "adhoc execute": return netCommandStage
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }

    private func gateways(_ env: AppEnvironment) async throws -> [GatewayEntry] {
        let owner = try BareJID(netAccount)
        await GatewayList.shared.load(owner, api: try env.api())
        await UIShots.until { GatewayList.shared.gateways(of: owner).filter(\.registers).allSatisfy { $0.registered != nil } }
        return GatewayList.shared.gateways(of: owner)
    }

    func testTheNetworksAndAGateway() async throws {
        let env = try await environment()
        let all = try await gateways(env)
        XCTAssertEqual(all.map(\.statusWord), ["Linked", "Through your server", "Not linked"])
        let size = CGSize(width: 393, height: 620)
        try await UIShots.shoot("networks/networks", env: env, size: size) { NetworksPage(account: all[0].account) }
        try await UIShots.shoot("networks/gateway", env: env, size: size) { GatewayPage(id: all[0].id) }
        try await UIShots.shoot("networks/gateway-unlinked", env: env, size: size) { GatewayPage(id: all[2].id) }
    }

    func testTheLinkAndCommandSheets() async throws {
        let env = try await environment()
        let all = try await gateways(env)
        let api = try env.api()
        try await UIShots.shoot("networks/link", env: env, size: CGSize(width: 393, height: 620)) {
            GatewayLinkSheet(entry: all[2], api: api)
        }
        let command = TackyAPI.AdhocCommand(node: "settings", name: "Settings", jid: netTelegram)
        try await UIShots.shoot("networks/command", env: env, size: CGSize(width: 393, height: 620)) {
            GatewayCommandSheet(command: command, account: all[0].account, api: api)
        }
    }

    func testAddContact() async throws {
        let env = try await environment()
        _ = try await gateways(env)
        try await UIShots.shoot("contacts/add-contact", env: env, size: CGSize(width: 393, height: 620)) {
            AddContactSheet(viewModel: Self.model(env, typed: "@durov")) { _ in }
        }
        try await UIShots.shoot("contacts/add-contact-address", env: env, size: CGSize(width: 393, height: 420)) {
            AddContactSheet(viewModel: Self.model(env, typed: "ann@example.org")) { _ in }
        }
    }

    private static func model(_ env: AppEnvironment, typed: String) -> AddContactViewModel {
        let model = AddContactViewModel(appEnv: env)
        model.contactJID = typed
        return model
    }
}
