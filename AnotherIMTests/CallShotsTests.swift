import SwiftUI
import XCTest
@testable import AnotherIM

/// Logged calls in a chat drawn into PNGs, for the eye: ours and theirs,
/// every state libtacky logs, audio and video, in both themes, at a
/// phone's width and a wide window's. Only with CALL_SHOTS_DIR set
/// (TEST_RUNNER_CALL_SHOTS_DIR for xcodebuild).
@MainActor
final class CallShotsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["CALL_SHOTS_DIR"], "no CALL_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CALL_SHOTS_DIR"] == nil ? XCTestSuite(name: "CallShotsTests (off)") : super.defaultTestSuite
    }

    func testTheCalls() throws {
        for style in [UIUserInterfaceStyle.dark, .light] {
            let theme = style == .dark ? "dark" : "light"
            try shoot("phone-\(theme)", width: 393, style: style)
            try shoot("wide-\(theme)", width: 820, style: style)
        }
    }

    // MARK: - Rows

    private static func call(_ state: String, _ direction: String, video: Bool = false, millis: Int = 0) -> [String: JSONValue] {
        [
            "from_jid": "peer@example.org",
            "content": ["type": "call", "state": .string(state), "direction": .string(direction), "video": .bool(video), "duration_ms": .number(Double(millis)), "sid": "s"]
        ]
    }

    /// A word either side, then a call of every kind between them.
    private static func messages() -> [TackyMessage] {
        var rows: [[String: JSONValue]] = [
            ["from_jid": "peer@example.org", "content": ["body": "Are you there?"]],
            call("ended", "out", millis: 125_000),
            call("missed", "in"),
            call("unanswered", "out", video: true),
            call("declined", "in"),
            call("declined", "out", video: true),
            call("other_device", "in"),
            call("failed", "out"),
            call("ended", "in", video: true, millis: 42_000),
            ["is_outgoing": true, "content": ["body": "I'll call you later"]]
        ]
        for index in rows.indices {
            rows[index]["timestamp"] = .number(Double(index + 1) * 60_000_000)
            rows[index]["jid"] = "peer@example.org"
            rows[index]["id"] = .string("m\(index)")
        }
        return rows.map { TackyMessage(.object($0)) }
    }

    // MARK: - Drawing

    private func shoot(_ name: String, width: CGFloat, style: UIUserInterfaceStyle) throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let peer = try BareJID("peer@example.org")
        // The contact takes calls: every row's telephone there and live.
        let callBack = ChatCallBack()
        callBack.update(shown: true, ready: true)
        let items = ChatScreenLayout.buildItems(Self.messages(), isGroupChat: false, highlightedTimestamp: nil)
        let list = ScrollEngineListView(items: items, cellContent: { (item: ChatScreenItem) -> AnyView in
            guard case .message(let container) = item else { return AnyView(Color.clear.frame(height: 20)) }
            return AnyView(ChatScreenViewMessage(
                avatars: env.avatars, owner: owner, chat: peer, container: container,
                canRetry: false, canReply: true, canReact: false, canEdit: false, canRetract: false, canForward: false,
                allowsPlaintextFallback: false, replyAuthor: "",
                onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                onMoreReactions: {}, onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {},
                callBack: callBack
            ))
        })
        .background(SharedStyle.Colors.ChatBackground.base)
        .environmentObject(env)
        let host = UIHostingController(rootView: list)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 900))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
