import SwiftUI
import XCTest
@testable import AnotherIM

/// A bubble's foot: the reactions, then the time and the marks. At a large text the reactions were squeezed to nothing
/// and the marks cut at the bubble's edge.
@MainActor
final class ChatBubbleFootTests: XCTestCase {
    private let room = CGFloat(300)

    func testTheMarksGoUnderReactionsThatLeaveThemNoRoom() {
        func height(_ width: CGFloat) -> CGFloat {
            size(ChatBubbleFoot {
                Color.clear.frame(width: 60, height: 20)
                Color.clear.frame(width: 100, height: 16)
            }, width).height
        }
        XCTAssertEqual(height(168), 20, "on one line")
        XCTAssertEqual(height(160), 40, "one under the other")
    }

    func testThePiecesGoToTheNextLineAndAWideOneTakesALine() {
        func lines(_ width: CGFloat) -> CGSize {
            size(ChatBubbleLines(alignment: .trailing) {
                Color.clear.frame(width: 60, height: 20)
                Color.clear.frame(width: 60, height: 20)
                Color.clear.frame(minWidth: 30, idealWidth: 200, minHeight: 20, idealHeight: 20, maxHeight: 20)
            }, width)
        }
        XCTAssertEqual(lines(400), CGSize(width: 328, height: 20))
        XCTAssertEqual(lines(200), CGSize(width: 200, height: 44))
        XCTAssertEqual(lines(100), CGSize(width: 100, height: 68))
    }

    /// the bubble of an edited message with a reaction, over the one without: taller by a line where they do not fit
    func testABubbleIsTallerWhereTheMarksDoNotFit() throws {
        for own in [false, true] {
            func height(_ text: DynamicTypeSize, _ reactions: Int, _ body: String = "Норма сдана") throws -> CGFloat {
                try size(bubble(own: own, reactions: reactions, text, body), room).height
            }
            // read from the right, so the time is on a line of its own without the reaction too
            let chip = try height(.large, 0, "שלום")
            XCTAssertLessThan(try height(.large, 1, "שלום") - chip, 16, "beside the time")
            let bare = try height(.accessibility5, 0)
            XCTAssertGreaterThan(try height(.accessibility5, 1) - bare, 50, "over the time")
            XCTAssertGreaterThan(try height(.accessibility5, 3) - bare, 100, "three do not fit on a line")
        }
    }

    /// VoiceOver says a reaction once
    func testAReactionIsSpokenOnce() async throws {
        try verifySpeaks()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = try UIHostingController(rootView: bubble(own: false, reactions: 1, .large))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let spoken = window.spoken().filter { $0.contains("❤️ 1") }
        XCTAssertEqual(spoken.count, 1, "\(window.spoken())")
        XCTAssertEqual(spoken.first?.components(separatedBy: "❤️ 1").count, 2, "\(spoken)")
    }

    private func bubble(own: Bool, reactions: Int, _ text: DynamicTypeSize, _ body: String = "Норма сдана") throws -> some View {
        let given = ["❤️", "👍", "🤣"].prefix(reactions).map { ($0, JSONValue(dictionaryLiteral: ("reactors", ["a"]))) }
        let message = TackyMessage([
            "timestamp": 1_760_000_000_000_000, "edited": true, "edited_ts": 1_760_000_060_000_000, "jid": "lena@example.org", "id": "m1",
            "is_outgoing": .bool(own), "server_status": "sent", "encryption": "omemo", "content": ["type": "text", "body": .string(body)],
            "reactions": .object(Dictionary(uniqueKeysWithValues: given))
        ])
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let container = try XCTUnwrap(ChatScreenLayout.buildItems([message]).compactMap { item -> ChatMessageContainerItem? in
            if case .message(let container) = item { container } else { nil }
        }.first)
        return ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("lena@example.org"), container: container,
            canRetry: false, canReply: true, canReact: true, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
        ).bubble
            .environmentObject(env)
            .environmentObject(env.avatars)
            .environment(\.dynamicTypeSize, text)
    }

    private func size(_ view: some View, _ width: CGFloat) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: .infinity))
    }
}

private extension NSObject {
    /// every label under it
    @MainActor
    func spoken() -> [String] {
        let inside = (accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((self as? UIView)?.subviews ?? [])
        return [accessibilityLabel].compactMap(\.self) + inside.flatMap { $0.spoken() }
    }
}
