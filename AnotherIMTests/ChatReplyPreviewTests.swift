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
        XCTAssertEqual(ChatQuote.kindPreview("image")?.icon, "photo")
        XCTAssertEqual(ChatQuote.kindPreview("image")?.label, "Picture")
        XCTAssertEqual(ChatQuote.kindPreview("file")?.icon, "doc")
        XCTAssertEqual(ChatQuote.kindPreview("voice")?.icon, "mic")
        XCTAssertEqual(ChatQuote.kindPreview("album")?.icon, "photo")
        for kind in ["image", "album", "video", "video_note", "voice", "audio", "sticker", "file"] {
            XCTAssertFalse(ChatQuote.kindPreview(kind)?.label.isEmpty ?? true, kind)
        }
    }

    @MainActor
    func testWordsHaveNoKind() {
        XCTAssertNil(ChatQuote.kindPreview(""))
        XCTAssertNil(ChatQuote.kindPreview("location"))
    }

    @MainActor
    func testAFileIsItsChatListKind() {
        func file(_ type: String, kind: String = "", mime: String = "") -> TackyAttachment {
            TackyMessage(.object(["timestamp": 1, "content": ["type": "media", "attachments": [[
                "url": "https://x/f", "type": .string(type), "kind": .string(kind), "mime": .string(mime)
            ]]]])).attachments[0]
        }
        XCTAssertEqual(ChatQuote.mediaKind(file("image")), .image)
        XCTAssertEqual(ChatQuote.mediaKind(file("file", mime: "video/mp4")), .video)
        XCTAssertEqual(ChatQuote.mediaKind(file("audio", kind: "voice")), .voice)
        XCTAssertEqual(ChatQuote.mediaKind(file("file", mime: "application/pdf")), .file)
    }
}
