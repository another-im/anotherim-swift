import XCTest
@testable import AnotherIM

/// A sent row's quote of a file (BUG_89_reply_quote_shows_aesgcm_url): libtacky
/// says what it is in `reply_kind` and quotes its caption or name, not its URL.
final class ChatReplyPreviewTests: XCTestCase {
    func testReplyKindIsRead() {
        let row = TackyMessage(["timestamp": 1, "reply_kind": "file", "reply_body": "n.pdf"])
        XCTAssertEqual(row.replyKind, "file")
        XCTAssertEqual(row.replyBody, "n.pdf")
        XCTAssertEqual(TackyMessage(["timestamp": 1, "reply_body": "hi"]).replyKind, "")
    }

    @MainActor
    func testAKindGivesAnIconAndWords() {
        // The chat list's glyphs (ChatMessagePreview.Kind) and its word for a picture.
        XCTAssertEqual(ChatReplyPreview.kindPreview("image")?.icon, "photo")
        XCTAssertEqual(ChatReplyPreview.kindPreview("image")?.label, "Photo")
        XCTAssertEqual(ChatReplyPreview.kindPreview("file")?.icon, "doc")
        XCTAssertEqual(ChatReplyPreview.kindPreview("voice")?.icon, "mic")
        XCTAssertEqual(ChatReplyPreview.kindPreview("album")?.icon, "photo")
        for kind in ["image", "album", "video", "video_note", "voice", "audio", "sticker", "file"] {
            XCTAssertFalse(ChatReplyPreview.kindPreview(kind)?.label.isEmpty ?? true, kind)
        }
    }

    @MainActor
    func testWordsHaveNoKind() {
        XCTAssertNil(ChatReplyPreview.kindPreview(""))
        XCTAssertNil(ChatReplyPreview.kindPreview("location"))
    }

    @MainActor
    func testAFileIsItsChatListKind() {
        func file(_ type: String, kind: String = "", mime: String = "") -> TackyAttachment {
            TackyMessage(.object(["timestamp": 1, "content": ["type": "media", "attachments": [[
                "url": "https://x/f", "type": .string(type), "kind": .string(kind), "mime": .string(mime)
            ]]]])).attachments[0]
        }
        XCTAssertEqual(ChatMessagePreview.kind(of: file("image")), .image)
        XCTAssertEqual(ChatMessagePreview.kind(of: file("file", mime: "video/mp4")), .video)
        XCTAssertEqual(ChatMessagePreview.kind(of: file("audio", kind: "voice")), .voice)
        XCTAssertEqual(ChatMessagePreview.kind(of: file("file", mime: "application/pdf")), .file)
    }
}
