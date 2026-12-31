import SwiftUI
import XCTest
@testable import AnotherIM

/// The chat list's rows are as wide as the list, and their heights are
/// measured at that width. The first measurement happens before the list
/// is in a window, at a width that is not the screen's: a long own
/// message was once hung off the right edge of a narrow phone and drawn
/// from its left edge, its text cut where the wider measurement ended.
@MainActor
final class ChatRowWidthTests: XCTestCase {
    private static let long = "This is a rather long outgoing message that certainly wraps over several lines on a phone, to see where the bubble lands."

    func testRowsSpanTheListAndWrapAtItsWidth() throws {
        let narrow = try rowFrames(width: 320)
        let wide = try rowFrames(width: 820)
        XCTAssertEqual(narrow.count, 4)
        XCTAssertEqual(wide.count, 4)
        for frame in narrow {
            XCTAssertEqual(frame.minX, 0, accuracy: 0.5)
            XCTAssertEqual(frame.width, 320, accuracy: 0.5)
        }
        for frame in wide {
            XCTAssertEqual(frame.minX, 0, accuracy: 0.5)
            XCTAssertEqual(frame.width, 820, accuracy: 0.5)
        }
        // The long rows (the second and third) wrap into more lines on the
        // narrow list; the short ones are one line on both.
        XCTAssertGreaterThan(narrow[1].height, wide[1].height + 10)
        XCTAssertGreaterThan(narrow[2].height, wide[2].height + 10)
        XCTAssertEqual(narrow[0].height, wide[0].height, accuracy: 0.5)
        XCTAssertEqual(narrow[3].height, wide[3].height, accuracy: 0.5)
    }

    /// Telegram's: on a phone and an iPad a share of the list by its width, on the Mac up to 36 from the far edge and
    /// never past 472
    func testABubbleReachesAsFarAsTelegrams() {
        XCTAssertEqual([393, 500, 600, 680, 1024].map { SharedStyle.Bubble.widest(in: $0, isMac: false) }, [314, 421, 467, 535, 622])
        XCTAssertEqual([400, 543, 544, 545, 700, 1200].map { SharedStyle.Bubble.widest(in: $0, isMac: true) }, [328, 471, 472, 472, 472, 472])
    }

    /// the column a row leaves gives back the list's width, and in selection mode the bubble keeps its width where the
    /// circle leaves it room
    func testABubblesLimitIsFromTheListsWidth() {
        func width(_ list: CGFloat, isSelecting: Bool) -> CGFloat {
            let beside = SharedStyle.Bubble.beside(isSelecting: isSelecting)
            let bubble = ChatBubbleWidth(isOwn: false, beside: beside) { Color.clear.frame(height: 20) }
            return UIHostingController(rootView: bubble).sizeThatFits(in: CGSize(width: list - beside, height: .infinity)).width
        }
        for list in [CGFloat(393), 600, 1024] {
            XCTAssertEqual(width(list, isSelecting: false), SharedStyle.Bubble.widest(in: list), accuracy: 0.5)
            XCTAssertEqual(width(list, isSelecting: true), SharedStyle.Bubble.widest(in: list), accuracy: 0.5)
        }
    }

    /// The message rows' frames, top to bottom, after the list has been in
    /// a window of `width` for a moment.
    private func rowFrames(width: CGFloat) throws -> [CGRect] {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let peer = try BareJID("peer@example.org")
        let rows: [(String, Bool)] = [("short", true), (Self.long, true), (Self.long, false), ("hi", false)]
        let messages = rows.enumerated().map { index, row in
            TackyMessage(.object([
                "timestamp": .number(Double(index + 1) * 1_000_000), "is_outgoing": .bool(row.1),
                "jid": "peer@example.org", "content": ["body": .string(row.0)]
            ]))
        }
        let items = ChatScreenLayout.buildItems(messages, isGroupChat: false, highlightedTimestamp: nil)
        let list = ScrollEngineListView(items: items, cellContent: { (item: ChatScreenItem) -> AnyView in
            guard case .message(let container) = item else { return AnyView(Color.clear.frame(height: 20)) }
            return AnyView(ChatMessageRow(
                avatars: env.avatars, owner: owner, chat: peer, container: container,
                canRetry: false, canReply: true, canReact: false, canEdit: false, canRetract: false, canForward: false,
                allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
            ))
        })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 900))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: list)
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        defer { window.isHidden = true }
        let collectionView = try XCTUnwrap(Self.descendants(of: window).compactMap { $0 as? UICollectionView }.first)
        return collectionView.visibleCells
            .filter { $0.frame.height > 20 } // not the day separator
            .map(\.frame)
            .sorted { $0.minY < $1.minY }
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
