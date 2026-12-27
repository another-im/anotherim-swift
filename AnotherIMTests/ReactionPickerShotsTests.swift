import SwiftUI
import XCTest
@testable import AnotherIM

/// The message menu with its reactions' full list open in it, the actions made way, drawn into PNGs for the eye: the
/// menu as it opens, then open, light and dark, and the search. Only with PICKER_SHOTS_DIR set
/// (TEST_RUNNER_PICKER_SHOTS_DIR for xcodebuild); a simulator launched with `MacMeasure` in its defaults draws the
/// Mac's measure in a Mac's window, the menu at the pointer and the bubble not lifted.
@MainActor
final class ReactionPickerShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["PICKER_SHOTS_DIR"], "no PICKER_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["PICKER_SHOTS_DIR"] == nil ? XCTestSuite(name: "ReactionPickerShotsTests (off)") : super.defaultTestSuite
    }

    func testTheFullListInTheMenu() async throws {
        let platform = SharedStyle.isMac ? "mac" : "phone"
        try await shoot("\(platform)-menu-light", style: .light, opened: false)
        try await shoot("\(platform)-open-light", style: .light, opened: true)
        try await shoot("\(platform)-open-dark", style: .dark, opened: true)
        try await shoot("\(platform)-open-largest", style: .light, opened: true, size: .accessibility5)
    }

    private func shoot(_ name: String, style: UIUserInterfaceStyle, opened: Bool, size text: DynamicTypeSize = .large) async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let message = TackyMessage(.object([
            "timestamp": 1_000_000, "is_outgoing": false, "jid": "lena@example.org", "from_jid": "lena@example.org", "id": "m1",
            "server_status": "sent", "content": ["type": "text", "body": "The gate code changed, it is 4512 now"],
            "reactions": ["👍": ["reactors": ["me@example.org"], "mine": true]]
        ]))
        let items = ChatScreenLayout.buildItems([message], isGroupChat: false, highlightedTimestamp: nil)
        guard case .message(let container) = try XCTUnwrap(items.last) else { return XCTFail("no message row") }
        let preferences = EmojiPreferences { nil }
        for emoji in ["🔥", "🎉", "🤝", "🌱"] {
            preferences.remember(emoji)
        }
        let row = ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("lena@example.org"), container: container,
            canRetry: false, canReply: true, canReact: true, canEdit: false, canRetract: true, canForward: true,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}, emoji: preferences
        )
        let size = SharedStyle.isMac ? CGSize(width: 1000, height: 700) : CGSize(width: 393, height: 852)
        let source = SharedStyle.isMac ? CGRect(x: 380, y: 180, width: 300, height: 44) : CGRect(x: 12, y: 300, width: 280, height: 64)
        let overlay = KitLiftOverlay(
            source: source,
            pointer: SharedStyle.isMac ? CGPoint(x: 520, y: 210) : nil,
            opened: opened ? KitMenuEntry.bar("reactions", AnyView(EmptyView())).id : nil,
            entries: row.menuEntries,
            onDismiss: {},
            lifted: { row.bubble }
        )
        let root = ZStack(alignment: .topLeading) {
            SharedStyle.Colors.ChatBackground.base.ignoresSafeArea()
            // the chat's own bubble, which the mac's menu leaves where it is
            if SharedStyle.isMac {
                row.bubble
                    .frame(width: source.width, height: source.height)
                    .offset(x: source.minX, y: source.minY)
            }
            overlay
        }
        .environmentObject(env)
        .environmentObject(env.avatars)
        .environment(\.dynamicTypeSize, text)
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
