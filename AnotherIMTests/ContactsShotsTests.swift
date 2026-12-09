import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt contacts drawn from a fake roster (`RebuildShotsCase`).
final class ContactsShotsTests: RebuildShotsCase {
    override var area: String { "contacts" }

    private static let account = "me@example.org"

    private func env() async throws -> AppEnvironment {
        let transport = FakeTransport()
        let account = Self.account
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list":
                return [.string(account)]

            case "account get":
                return ["jid": .string(account), "enabled": true]

            case "roster get":
                return [
                    ["jid": "ann@example.org", "name": "Ann Lee", "subscription": "both", "groups": ["Friends"]],
                    ["jid": "bob@example.org", "name": "Bob", "subscription": "both", "groups": ["Friends"]],
                    ["jid": "carol@work.example", "name": "Carol Diaz", "subscription": "both", "groups": ["Work"]],
                    ["jid": "dave@example.net", "name": "Dave", "subscription": "none", "ask": "subscribe", "groups": []],
                    ["jid": "erin@example.org", "subscription": "to", "groups": []]
                ]

            case "blocking list":
                return []

            case "nick get":
                return ""

            default:
                return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        _ = try? await env.reloadAccounts()
        return env
    }

    func testListAndCard() async throws {
        let env = try await env()
        let list = ContactsListViewModel(appEnv: env)
        await list.activate()
        try shootAll("list", env: env, settle: 2) {
            NavigationStack { ContactsListScreen(viewModel: list) }
        }
        let owner = try BareJID(Self.account)
        let peer = try BareJID("ann@example.org")
        try shootAll("card", env: env, height: 1300, settle: 2.5) {
            NavigationStack { ContactInfoScreen(viewModel: ContactInfoViewModel(appEnv: env, owner: owner, peerJID: peer, initialItem: nil)) }
        }
        list.deactivate()
    }

    func testSheets() async throws {
        let env = try await env()
        try shootAll("add", env: env) {
            AddContactScreen(viewModel: .init(appEnv: env), onOpenSelfChat: { _ in })
        }
        try shootAll("qr", env: env, large: false) {
            ContactAddressQRSheet(name: "Ann Lee", jid: "ann@example.org")
        }
        try shootAll("invite", env: env, large: false) {
            InviteContactSheet(env: env)
        }
        let target = try XCTUnwrap(ReportTarget.person(try BareJID("spam@example.net"), name: "Spammer", account: try BareJID(Self.account)))
        try shootAll("report", env: env) {
            ReportSheet(target: target, api: nil) { _ in }
        }
    }
}
