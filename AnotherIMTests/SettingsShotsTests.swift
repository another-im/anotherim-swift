import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt settings drawn from a fake backend (`RebuildShotsCase`): two accounts, one off.
final class SettingsShotsTests: RebuildShotsCase {
    override var area: String { "settings" }

    private static let accounts = ["ann@example.org", "work@another.im"]

    /// a teal square, the account's own picture (plan item 40)
    nonisolated private static let picture: String = {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            UIColor.white.setFill()
            context.fill(CGRect(x: 20, y: 20, width: 24, height: 24))
        }
        return image.pngData()?.base64EncodedString() ?? ""
    }()

    private var transport = FakeTransport()

    private func env() async throws -> AppEnvironment {
        transport = FakeTransport()
        let transport = transport
        let accounts = Self.accounts
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list":
                return JSONValue.array(accounts.map { JSONValue.string($0) })

            case "account get":
                let jid = frame.args["acc"].stringValue.isEmpty ? frame.args["jid"].stringValue : frame.args["acc"].stringValue
                return ["jid": .string(jid.isEmpty ? accounts[0] : jid), "enabled": .bool(jid != accounts[1])]

            case "nick get":
                return "Ann"

            case "blocking list":
                return ["spam@example.net", "bot@example.com"]

            case "blocking supported":
                return true

            case "avatar data":
                return .string(Self.picture)

            default:
                return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        _ = try? await env.reloadAccounts()
        return env
    }

    func testMainAndCategories() async throws {
        let env = try await env()
        let settings = SettingsViewModel(appEnv: env)
        await settings.activate()
        env.avatars.start()
        try await Task.sleep(for: .milliseconds(200))
        transport.emit("avatar", "Update", ["acc": .string(Self.accounts[0]), "jid": .string(Self.accounts[0]), "hash": "own"])
        try await shootAllAwaiting("main", env: env, settle: .seconds(3)) {
            NavigationStack { SettingsScreen(viewModel: settings, presentation: .tab) }
        }
        try shootAll("privacy", env: env, height: 1400) {
            NavigationStack { PrivacySettingsScreen(appEnv: env) }
        }
        try shootAll("security", env: env, large: false) {
            NavigationStack { SecuritySettingsScreen() }
        }
        try shootAll("notifications", env: env, large: false) {
            NavigationStack { NotificationsSettingsScreen() }
        }
        try shootAll("appearance", env: env) {
            NavigationStack { InterfaceSettingsScreen() }
        }
        UserDefaults.standard.set(AppAccent.pink.rawValue, forKey: AppAccent.defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: AppAccent.defaultsKey) }
        try shootAll("appearance-pink", env: env, large: false) {
            NavigationStack { InterfaceSettingsScreen() }
                .environment(\.appAccent, .pink)
        }
        try shootAll("storage", env: env, large: false) {
            NavigationStack { AttachmentsSettingsScreen() }
        }
    }

    func testAccount() async throws {
        let env = try await env()
        let record = try XCTUnwrap(env.accounts.first)
        try shootAll("account", env: env, height: 1500, settle: 2.5) {
            NavigationStack { AccountSettingsScreen(viewModel: AccountSettingsViewModel(appEnv: env, account: record)) }
        }
        try shootAll("blocked", env: env, large: false, settle: 2) {
            NavigationStack { BlockedContactsScreen(appEnv: env, account: record.bareJID) }
        }
        try shootAll("status", env: env, large: false) {
            OwnStatusSheet(model: OwnStatusModel(acc: record.bareJID.rawValue, api: { nil }))
        }
        try shootAll("backup", env: env, large: false) {
            BackupExportSheet(appEnv: env)
        }
        try shootAll("password", env: env, large: false) {
            AccountPasswordSheet(title: "Change password", footer: "Changed at the server (XEP-0077) and kept here") { _ in }
        }
        try shootAll("debug", env: env, large: false) {
            NavigationStack { DebugSettingsScreen(accounts: env.accounts) }
        }
    }
}
