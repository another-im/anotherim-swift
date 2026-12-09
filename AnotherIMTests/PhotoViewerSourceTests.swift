import Foundation
import XCTest
@testable import AnotherIM

/// The viewer's pictures: the chat's, oldest first, read around the opened one (item 17).
@MainActor
final class PhotoViewerSourceTests: XCTestCase {
    private func row(_ stamp: Int64, _ name: String, mime: String = "image/jpeg", type: String = "image") -> JSONValue {
        let file: JSONValue = ["url": .string("https://x/\(name)"), "mime": .string(mime), "type": .string(type)]
        return ["timestamp": .number(Double(stamp)), "id": .string("m\(stamp)"), "from_jid": "ann@example.org", "content": ["type": "media", "body": "", "attachments": [file]]]
    }

    func testThePicturesAroundTheOpenedOneAreReadOldestFirst() async throws {
        let (backend, transport) = try await makeBackend()
        let rows: JSONValue = [row(3, "c.jpg"), row(2, "b.pdf", mime: "application/pdf", type: "file"), row(1, "a.jpg")]
        transport.answerRequests { frame in frame.method == "media" ? rows : .null }
        let opened = PhotoViewerItem(message: TackyMessage(row(1, "a.jpg")), attachment: TackyMessage(row(1, "a.jpg")).attachments[0])
        let source = PhotoViewerSource(opened: opened, api: TackyAPI(backend: backend), owner: try BareJID("me@example.org"), chat: "ann@example.org")
        await source.loadAround()
        XCTAssertEqual(source.items.map(\.attachment.url), ["https://x/a.jpg", "https://x/c.jpg"], "the file is no picture")
        XCTAssertEqual(source.index(of: opened.id), 0)
        XCTAssertEqual(source.items.first?.sender, "ann@example.org")
    }
}
