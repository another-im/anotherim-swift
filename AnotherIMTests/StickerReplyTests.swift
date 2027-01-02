import SwiftUI
import XCTest
@testable import AnotherIM

/// A sticker under the quote it answers, the quote wider than it: ours at the trailing edge, theirs at the leading one,
/// in a chat and in a room, with its reactions under it. With CHAT_SHOTS_DIR set (TEST_RUNNER_CHAT_SHOTS_DIR for
/// xcodebuild) the rows are drawn into a PNG too.
@MainActor
final class StickerReplyTests: XCTestCase {
    private static let width = CGFloat(393)
    private static let author = "Председатель приёмной комиссии Борис Гусев-Ропшин"
    private let env = AppEnvironment.makeForTesting(transport: FakeTransport())

    func testAStickerStaysAtItsSideUnderAWiderQuote() throws {
        for isRoom in [false, true] {
            for reactions in [0, 1] {
                for own in [false, true] {
                    let name = "own \(own), room \(isRoom), reactions \(reactions)"
                    let wide = try red(row(own: own, isRoom: isRoom, author: Self.author, reactions: reactions))
                    let bare = try red(row(own: own, isRoom: isRoom, author: nil, reactions: reactions))
                    XCTAssertEqual(wide.upperBound - wide.lowerBound, ChatStickerPicture.side, accuracy: 1, name)
                    XCTAssertEqual(wide.lowerBound, bare.lowerBound, accuracy: 1, "where it stands with no quote: \(name)")
                    XCTAssertEqual(own, wide.lowerBound > Self.width / 2 - ChatStickerPicture.side / 2, name)
                }
            }
        }
    }

    func testShots() throws {
        guard let dir = ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"] else { throw XCTSkip("no CHAT_SHOTS_DIR") }
        for isRoom in [false, true] {
            let rows = try [(false, Self.author, 0), (true, Self.author, 0), (true, Self.author, 2), (true, "Ася", 0)].map { own, author, reactions in
                try AnyView(row(own: own, isRoom: isRoom, author: author, reactions: reactions))
            }
            let image = draw(ForEach(rows.indices, id: \.self) { rows[$0] }, height: 1150)
            let url = URL(fileURLWithPath: dir).appendingPathComponent("sticker-reply-\(isRoom ? "room" : "chat").png")
            try XCTUnwrap(image.pngData()).write(to: url)
        }
    }

    private func row(own: Bool, isRoom: Bool, author: String?, reactions: Int) throws -> some View {
        let given = ["❤️", "👍"].prefix(reactions).map { ($0, JSONValue(dictionaryLiteral: ("reactors", ["a"]))) }
        let picture: JSONValue = [
            "url": "https://example.org/norma.png", "type": "image", "mime": "image/png", "thumb": .string(Self.redURI), "width": 512, "height": 512
        ]
        var fields: [String: JSONValue] = [
            "timestamp": 1_760_000_000_000_000, "jid": "lena@example.org", "id": "m1", "is_outgoing": .bool(own), "server_status": "sent",
            "nick": "lena", "sticker": true, "content": ["type": "media", "caption": "", "attachments": [picture]],
            "reactions": .object(Dictionary(uniqueKeysWithValues: given))
        ]
        if author != nil {
            fields["reply_id"] = "m0"
            fields["reply_body"] = "Норма съедена"
        }
        let container = try XCTUnwrap(ChatScreenLayout.buildItems([TackyMessage(.object(fields))], isGroupChat: isRoom).compactMap { item in
            if case .message(let container) = item { container } else { nil }
        }.first)
        return ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("lena@example.org"), container: container,
            canRetry: false, canReply: true, canReact: true, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: author ?? "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}, isGroupChat: isRoom
        )
    }

    private func draw(_ rows: some View, height: CGFloat) -> UIImage {
        let root = VStack(spacing: 0) {
            rows
            Spacer(minLength: 0)
        }
        .background(SharedStyle.Colors.ChatBackground.base)
        .environmentObject(env)
        .environmentObject(env.avatars)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.width, height: height))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// from the first to the last column with the sticker's red in it
    private func red(_ row: some View) throws -> ClosedRange<CGFloat> {
        let image = try XCTUnwrap(draw(row, height: 500).cgImage)
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        try XCTUnwrap(context).draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let columns = (0 ..< width).filter { x in
            // a whole run of it: a heart on a chip is red too
            (0 ..< height).count { y in
                let at = (y * width + x) * 4
                return bytes[at] > 220 && bytes[at + 1] < 60 && bytes[at + 2] < 60
            } > height / 5
        }
        let scale = CGFloat(width) / Self.width
        return try CGFloat(XCTUnwrap(columns.first)) / scale ... CGFloat(XCTUnwrap(columns.last) + 1) / scale
    }

    private static let redURI = "data:image/png;base64," + UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
        UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    }.base64EncodedString()
}
