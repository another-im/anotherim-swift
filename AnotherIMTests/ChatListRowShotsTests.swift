import SwiftUI
import XCTest
@testable import AnotherIM

/// Pictures of chat list rows for the eye, a two-line preview with and without the open lock. Only with
/// CHAT_ROW_SHOTS_DIR set (TEST_RUNNER_CHAT_ROW_SHOTS_DIR for xcodebuild).
@MainActor
final class ChatListRowShotsTests: XCTestCase {
    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CHAT_ROW_SHOTS_DIR"] == nil ? XCTestSuite(name: "ChatListRowShotsTests (off)") : super.defaultTestSuite
    }

    private func item(_ jid: String, name: String, body: String, encrypted: Bool, room: Bool = false) throws -> ChatListItem {
        var message: [String: JSONValue] = [
            "timestamp": 1_796_000_000_000_000, "jid": .string(jid), "id": .string(jid), "from_jid": .string(jid),
            "server_status": "sent", "content": ["type": "text", "body": .string(body)]
        ]
        if encrypted { message["encryption"] = "omemo" }
        var object: [String: JSONValue] = [
            "jid": .string(jid), "name": .string(name), "kind": room ? "groupchat" : "chat", "source": "roster",
            "subscription": "both", "last_message": .object(message), "last_activity": 1_796_000_000_000_000
        ]
        if room { object["groupchat"] = true }
        return ChatListItem(owner: try BareJID("me@example.org"), entry: ChatEntry(.object(object)))
    }

    func testAPreviewWrapsUnderItsMark() throws {
        let dir = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["CHAT_ROW_SHOTS_DIR"]))
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let long = "Norma vypolnena na sto dvadcat procentov, brigadir dovolen, zavtra opyat k shesti utra"
        let items = [
            try item("ann@example.org", name: "Ann", body: long, encrypted: false),
            try item("bob@example.org", name: "Bob", body: long, encrypted: true),
            try item("room@muc.example.org", name: "Etc norm factory", body: long, encrypted: false, room: true)
        ]
        let list = VStack(spacing: 0) {
            ForEach(items) { item in
                ChatListRow(
                    avatars: env.avatars, item: item, displayName: item.entry.name, isBlocked: false,
                    onMute: { _ in }, onUnmute: {}, onPin: { _ in }, onBlock: nil, onUnblock: nil
                )
            }
        }
        .environmentObject(env)
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            let host = UIHostingController(rootView: list.background(SharedStyle.Colors.Background.light))
            host.overrideUserInterfaceStyle = style
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 300))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = host
            window.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("rows-\(name).png"))
        }
    }
}
