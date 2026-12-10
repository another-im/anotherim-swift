import SwiftUI
import XCTest
@testable import AnotherIM

/// The card in the narrow info panel and a settings page, at the default text size and the largest step, for the
/// rows' insets and the card's tiles (`RebuildShotsCase`); the Mac's measure with `MacMeasure` in the defaults.
final class MacInsetsShotsTests: RebuildShotsCase {
    override var area: String { SharedStyle.isMac ? "mac-insets-mac" : "mac-insets-phone" }

    private static let account = "me@example.org"

    private func env() async throws -> AppEnvironment {
        let transport = FakeTransport()
        let account = Self.account
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "roster get": return [["jid": "ann@example.org", "name": "Ann Lee", "subscription": "both", "groups": []]]
            case "blocking list": return []
            case "nick get": return ""
            case "presence get": return ["show": "available"]

            case "presence resources":
                return [
                    "d4-k9s2mXq0": ["show": "available", "client": ["name": "another.im (iOS)"]],
                    "d7J-p3Lr8wZ": ["show": "available", "client": ["name": "another.im (macOS)"]]
                ]

            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        _ = try? await env.reloadAccounts()
        return env
    }

    func testCardAndSettingsPage() async throws {
        let env = try await env()
        let owner = try BareJID(Self.account)
        let peer = try BareJID("ann@example.org")
        defer { TextScale.shared.setStep(TextScale.defaultStep) }
        for (suffix, step) in [("", TextScale.defaultStep), ("-largest", TextScale.steps.last ?? 1.5)] {
            TextScale.shared.setStep(step)
            try await shootAwaiting("card\(suffix)", env: env, style: .light, width: 300, height: 1100, settle: .seconds(2.5)) {
                NavigationStack { ContactInfoScreen(viewModel: ContactInfoViewModel(appEnv: env, owner: owner, peerJID: peer, initialItem: nil)) }
            }
            try await shootAwaiting("privacy\(suffix)", env: env, style: .light, width: 420, height: 1300) {
                NavigationStack { PrivacySettingsScreen(appEnv: env) }
            }
        }
    }
}
