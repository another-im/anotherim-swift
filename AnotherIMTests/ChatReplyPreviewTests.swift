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
        XCTAssertEqual(ChatReplyPreview.kindPreview("image")?.icon, "photo.fill")
        XCTAssertEqual(ChatReplyPreview.kindPreview("file")?.icon, "doc.fill")
        XCTAssertEqual(ChatReplyPreview.kindPreview("voice")?.icon, "waveform")
        for kind in ["image", "video", "video_note", "voice", "audio", "sticker", "file"] {
            XCTAssertFalse(ChatReplyPreview.kindPreview(kind)?.label.isEmpty ?? true, kind)
        }
    }

    @MainActor
    func testWordsHaveNoKind() {
        XCTAssertNil(ChatReplyPreview.kindPreview(""))
        XCTAssertNil(ChatReplyPreview.kindPreview("location"))
    }
}
