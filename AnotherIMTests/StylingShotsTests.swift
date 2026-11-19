import SwiftUI
import XCTest
@testable import AnotherIM

/// Styled bubbles (XEP-0393) drawn by the chat's own list into PNGs, for
/// the eye: anotherim-js's mock history's styled rows, a mention, an
/// action, a reply and our own block, light and dark, with "Format text"
/// on and off. Only with STYLING_SHOTS_DIR set (TEST_RUNNER_STYLING_SHOTS_DIR
/// for xcodebuild).
@MainActor
final class StylingShotsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["STYLING_SHOTS_DIR"], "no STYLING_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MessageStyling.defaultsKey)
        super.tearDown()
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["STYLING_SHOTS_DIR"] == nil ? XCTestSuite(name: "StylingShotsTests (off)") : super.defaultTestSuite
    }

    func testTheChat() throws {
        try shoot("chat-light", style: .light)
        try shoot("chat-dark", style: .dark)
        UserDefaults.standard.set(false, forKey: MessageStyling.defaultsKey)
        try shoot("chat-plain", style: .light)
    }

    func testTheChatListPreviews() throws {
        let lines = Self.messages().map { ChatMessagePreview.text(for: $0, groupchat: false, limit: 60) }
        let view = VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(2)
            }
        }
        .padding()
        .frame(width: 393, alignment: .leading)
        .background(SharedStyle.Colors.Background.light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("list-previews.png"))
    }

    private func shoot(_ name: String, style: UIUserInterfaceStyle) throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let peer = try BareJID("pavel@another.im")
        let items = ChatScreenLayout.buildItems(Self.messages(), isGroupChat: false, highlightedTimestamp: nil)
        let list = ScrollEngineListView(items: items, cellContent: { (item: ChatScreenItem) -> AnyView in
            guard case .message(let container) = item else { return AnyView(Color.clear.frame(height: 20)) }
            return AnyView(ChatScreenViewMessage(
                avatars: env.avatars, owner: owner, chat: peer, container: container,
                canRetry: false, canReply: true, canReact: false, canEdit: false, canRetract: false, canForward: false,
                allowsPlaintextFallback: false, replyAuthor: "Pavel", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                onMoreReactions: {}, onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
            ))
        })
        let host = UIHostingController(rootView: list.background(SharedStyle.Colors.ChatBackground.base))
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 1500))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }

    // MARK: The rows (anotherim-js protocol/mock/fixtures.ts, and more)
    private static func run(_ text: String, _ styles: [String] = [], marker: Bool = false) -> JSONValue {
        ["text": .string(text), "styles": .array(styles.map { .string($0) }), "marker": .bool(marker)]
    }

    private static func span(_ style: String, _ text: String, over: [String] = []) -> [JSONValue] {
        let character = ["bold": "*", "italic": "_", "strike": "~", "mono": "`"][style] ?? ""
        return [run(character, over + [style], marker: true), run(text, over + [style]), run(character, over + [style], marker: true)]
    }

    private static func line(_ runs: [JSONValue]) -> JSONValue {
        ["kind": "plain", "runs": .array(runs)]
    }

    private static func row(_ index: Int, _ body: String, _ styled: [JSONValue], extra: [String: JSONValue] = [:]) -> TackyMessage {
        var fields: [String: JSONValue] = [
            "timestamp": .number(Double(index + 1) * 60_000_000), "jid": "pavel@another.im", "from_jid": "pavel@another.im",
            "content": ["type": "text", "body": .string(body)], "styled": .array(styled)
        ]
        fields.merge(extra) { _, new in new }
        return TackyMessage(.object(fields))
    }

    static func messages() -> [TackyMessage] {
        [
            row(0, "\u{1F986} The build is green: *bold*, _italic_, `code` and ~struck~.", [line(
                [run("\u{1F986} The build is green: ")] + span("bold", "bold") + [run(", ")] + span("italic", "italic")
                    + [run(", ")] + span("mono", "code") + [run(" and ")] + span("strike", "struck") + [run(".")]
            )]),
            row(1, "Here is the fix:\n```tcl\nproc styled {b} { styling::parse $b }\n```", [
                line([run("Here is the fix:")]),
                ["kind": "pre", "text": "proc styled {b} { styling::parse $b }", "lang": "tcl", "fence": true]
            ], extra: ["is_outgoing": true]),
            row(2, ">> Did the archive relink?\n> It did, once I deleted the old one.\nStill true, and ~slower~ faster now.", [
                ["kind": "quote", "depth": 1, "blocks": [
                    ["kind": "quote", "depth": 2, "blocks": [line([run("Did the archive relink?")])]],
                    line([run("It did, once I deleted the old one.")])
                ]],
                line([run("Still true, and ")] + span("strike", "slower") + [run(" faster now.")])
            ]),
            row(3, "This is *`monospace and bold`* and _*both*_", [line(
                [run("This is "), run("*", ["bold"], marker: true)] + span("mono", "monospace and bold", over: ["bold"])
                    + [run("*", ["bold"], marker: true), run(" and "), run("_", ["italic"], marker: true)]
                    + span("bold", "both", over: ["italic"]) + [run("_", ["italic"], marker: true)]
            )], extra: ["is_outgoing": true]),
            row(4, "```\nann@undercity ~> free -m\n              total        used\nMem:          32012       10230\n```", [
                ["kind": "pre", "text": "ann@undercity ~> free -m\n              total        used\nMem:          32012       10230", "lang": "", "fence": true]
            ]),
            row(5, "/me waves at *Ann*", [line([run("waves at ")] + span("bold", "Ann"))], extra: ["me": true]),
            row(6, "> the old line\nand *the answer*", [
                ["kind": "quote", "depth": 1, "blocks": [line([run("the old line")])]],
                line([run("and ")] + span("bold", "the answer"))
            ], extra: ["reply_to_ts": 60_000_000, "reply_body": "the old line", "reply_id": "r1"]),
            row(7, "@Ann the terms are at https://another.im/terms, the web app at web.telegram.org", [], extra: [
                "mentions": [["begin": 0, "end": 4, "uri": "xmpp:ann@another.im"]]
            ]),
            row(8, "see *this* first: https://dev.another.im/another-im", [line(
                [run("see ")] + span("bold", "this") + [run(" first: https://dev.another.im/another-im")]
            )], extra: ["is_outgoing": true])
        ]
    }
}
