import SwiftUI
import XCTest
@testable import AnotherIM

/// Reply quotes in bubbles drawn into PNGs, for the eye: theirs and ours,
/// a quoted text, a quoted picture, a long quote, in both themes, at a
/// phone's width and a wide window's. Only with REPLY_SHOTS_DIR set
/// (TEST_RUNNER_REPLY_SHOTS_DIR for xcodebuild); a simulator launched with
/// `MacMeasure` in its defaults draws the Mac's measure.
@MainActor
final class ReplyShotsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["REPLY_SHOTS_DIR"], "no REPLY_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["REPLY_SHOTS_DIR"] == nil ? XCTestSuite(name: "ReplyShotsTests (off)") : super.defaultTestSuite
    }

    func testTheQuotes() throws {
        for style in [UIUserInterfaceStyle.dark, .light] {
            let theme = style == .dark ? "dark" : "light"
            try shoot("phone-\(theme)", width: 393, style: style)
            try shoot("wide-\(theme)", width: 820, style: style)
        }
    }

    // MARK: - Rows

    private static let long = "Long quoted words that go on and on, more than a line or two can hold in any bubble, "
        + "so the quote has to cut them somewhere and say so with an ellipsis at its end."

    /// The originals, then the replies to them: words of theirs and ours,
    /// a picture of theirs with no caption.
    private static func messages() -> [TackyMessage] {
        var rows: [[String: JSONValue]] = [
            ["from_jid": "peer@example.org", "content": ["type": "media", "caption": "", "attachments": [[
                "url": "https://example.org/p.jpg", "type": "image", "name": "p.jpg", "mime": "image/jpeg",
                "thumb": .string(pngURI()), "width": 640, "height": 480
            ]]]],
            ["is_outgoing": true, "content": ["body": "ыых"], "id": "b"],
            ["from_jid": "peer@example.org", "content": ["body": "словно можно и тему задать"], "id": "c"],
            ["from_jid": "peer@example.org", "content": ["body": "возможно даже нужно \\"],
                "reply_id": "c", "reply_to_ts": 3_000_000, "reply_body": "словно можно и тему задать", "reply_author_jid": "peer@example.org"],
            ["is_outgoing": true, "content": ["body": "баг в MucSub (вероятно даже в upstream)"],
                "reply_id": "b", "reply_to_ts": 2_000_000, "reply_body": "ыых", "reply_author_jid": "me@example.org"],
            ["is_outgoing": true, "content": ["body": "Nice one"],
                "reply_id": "a", "reply_to_ts": 1_000_000, "reply_body": "", "reply_kind": "image", "reply_author_jid": "peer@example.org"],
            ["from_jid": "peer@example.org", "content": ["body": "Indeed"],
                "reply_id": "a", "reply_to_ts": 1_000_000, "reply_body": "", "reply_kind": "image", "reply_author_jid": "peer@example.org"],
            ["from_jid": "peer@example.org", "content": ["body": "Yes"],
                "reply_id": "b", "reply_to_ts": 2_000_000, "reply_body": .string(long), "reply_author_jid": "me@example.org"],
            ["is_outgoing": true, "content": ["body": .string(long)],
                "reply_id": "c", "reply_to_ts": 3_000_000, "reply_body": "ok", "reply_author_jid": "peer@example.org"],
            ["is_outgoing": true, "content": ["body": "ok"], "reply_body": "Gone a long time ago", "reply_author_jid": "peer@example.org"]
        ]
        for index in rows.indices {
            rows[index]["timestamp"] = .number(Double(index + 1) * 1_000_000)
            rows[index]["jid"] = "peer@example.org"
            if rows[index]["id"] == nil { rows[index]["id"] = .string("m\(index)") }
        }
        return rows.map { TackyMessage(.object($0)) }
    }

    private static func pngURI() -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            UIColor.systemOrange.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 20, y: 10, width: 24, height: 24))
        }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    // MARK: - Drawing

    private func shoot(_ name: String, width: CGFloat, style: UIUserInterfaceStyle) throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let peer = try BareJID("peer@example.org")
        let messages = Self.messages()
        let items = ChatScreenLayout.buildItems(messages, isGroupChat: false, highlightedTimestamp: nil)
        let list = ScrollEngineListView(items: items, cellContent: { (item: ChatScreenItem) -> AnyView in
            guard case .message(let container) = item else { return AnyView(Color.clear.frame(height: 20)) }
            let message = container.message
            return AnyView(ChatScreenViewMessage(
                avatars: env.avatars, owner: owner, chat: peer, container: container,
                canRetry: false, canReply: true, canReact: false, canEdit: false, canRetract: false, canForward: false,
                allowsPlaintextFallback: false, replyAuthor: message.replyAuthorJID == owner.rawValue ? "You" : "koplenov",
                onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                onMoreReactions: {}, onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {},
                replyTarget: messages.first { $0.timestamp == message.replyToTimestamp }
            ))
        })
        .safeAreaInset(edge: .bottom) {
            // The composer's banners, replying and forwarding.
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                ChatReplyPreview(
                    author: "koplenov", quotedBody: "", retracted: false, attachments: messages[0].attachments,
                    leadingIcon: "arrowshape.turn.up.left", accentColor: SharedStyle.Colors.Elements.active, action: nil
                )
                ChatReplyPreview(
                    author: "You", quotedBody: Self.long, retracted: false, attachments: [],
                    leadingIcon: "arrowshape.turn.up.right", accentColor: SharedStyle.Colors.Elements.active, action: nil
                )
            }
            .padding(SharedStyle.Padding.small)
            .background(SharedStyle.Colors.Chat.inbound)
        }
        .background(SharedStyle.Colors.ChatBackground.base)
        .environmentObject(env)
        let host = UIHostingController(rootView: list)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 1250))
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
