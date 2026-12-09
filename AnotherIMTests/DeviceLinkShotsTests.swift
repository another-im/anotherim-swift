import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt device link drawn without a server (`RebuildShotsCase`): the sheet before a code is asked for, and the
/// sign-in's scan screen (no camera on a simulator).
final class DeviceLinkShotsTests: RebuildShotsCase {
    override var area: String { "devicelink" }

    func testSheetAndScan() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        try await env.xmppRuntime().start()
        let account = try BareJID("ann@another.im")
        try await shootAllAwaiting("sheet", env: env) { DeviceLinkSheet(env: env, account: account) }
        try await shootAllAwaiting("scan", env: env) { NavigationStack { DeviceLinkScanScreen(env: env) } }
    }
}
