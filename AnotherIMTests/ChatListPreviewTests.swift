import XCTest
@testable import AnotherIM

/// The chat list row of a file is its glyph and its word, never a picture
/// (anotherim-js `test/chat-list-media.test.ts`, `previewParts`): "Picture",
/// "Video", a note's kind, a file's name, a sticker's emoji or "Sticker".
final class ChatListPreviewTests: XCTestCase {
    private func media(
        _ type: String,
        name: String = "p.jpg",
        mime: String = "image/jpeg",
        kind: String = "",
        caption: String = "",
        extra: [String: JSONValue] = [:]
    ) -> TackyMessage {
        var row: [String: JSONValue] = [
            "timestamp": 5, "from_jid": "mari@example.org",
            "content": ["type": "media", "caption": .string(caption), "attachments": [[
                "url": .string("https://x/\(name)"), "type": .string(type), "name": .string(name), "mime": .string(mime),
                "kind": .string(kind), "thumb": "data:image/webp;base64,UklGRg=="
            ]]]
        ]
        row.merge(extra) { _, new in new }
        return TackyMessage(.object(row))
    }

    func testAPictureIsItsGlyphAndPicture() {
        let parts = ChatMessagePreview.parts(for: media("image"))
        XCTAssertEqual(parts, .init(lead: "", forwarded: false, kind: .image, words: "Picture"))
        XCTAssertEqual(ChatMessagePreview.Kind.image.symbol, "photo")
    }

    func testOurOwnIsLedByYou() {
        let parts = ChatMessagePreview.parts(for: media("image", extra: ["is_outgoing": true]))
        XCTAssertEqual(parts.lead, "You")
        XCTAssertEqual(parts.kind, .image)
        XCTAssertEqual(parts.words, "Picture")
    }

    func testTheCaptionFollowsTheGlyph() {
        let parts = ChatMessagePreview.parts(for: media("image", caption: "the  roof\n"))
        XCTAssertEqual(parts.kind, .image)
        XCTAssertEqual(parts.words, "the roof")
    }

    func testAShareLinkIsNoCaption() {
        let parts = ChatMessagePreview.parts(for: media("image", caption: "aesgcm://up.example/p.jpg#00ff"))
        XCTAssertEqual(parts.words, "Picture")
        XCTAssertEqual(ChatMessagePreview.text(for: media("image", caption: "aesgcm://up.example/p.jpg#00ff")), "Photo")
    }

    func testVideosAndNotesAreNamedForWhatTheyAre() {
        let clip = ChatMessagePreview.parts(for: media("video", name: "v.mp4", mime: "video/mp4"))
        XCTAssertEqual(clip.kind, .video)
        XCTAssertEqual(clip.words, "Video")
        let circle = ChatMessagePreview.parts(for: media("video", name: "c.mp4", mime: "video/mp4", kind: "video_note"))
        XCTAssertEqual(circle.kind, .video)
        XCTAssertEqual(circle.words, "Video message")
        let gif = ChatMessagePreview.parts(for: media("video", name: "g.mp4", mime: "video/mp4", kind: "animation"))
        XCTAssertEqual(gif.words, "GIF")
        let voice = ChatMessagePreview.parts(for: media("audio", name: "n.ogg", mime: "audio/ogg", kind: "voice"))
        XCTAssertEqual(voice.kind, .voice)
        XCTAssertEqual(voice.words, "Voice message")
        XCTAssertEqual(ChatMessagePreview.Kind.voice.symbol, "mic")
    }

    func testAFileIsItsName() {
        let parts = ChatMessagePreview.parts(for: media("file", name: "a.pdf", mime: "application/pdf"))
        XCTAssertEqual(parts.kind, .file)
        XCTAssertEqual(parts.words, "a.pdf")
        let audio = ChatMessagePreview.parts(for: media("audio", name: "song.mp3", mime: "audio/mpeg"))
        XCTAssertEqual(audio.kind, .file)
        XCTAssertEqual(audio.words, "song.mp3")
    }

    func testAStickerIsItsEmojiOrSticker() {
        let emoji = media("image", name: "1.webp", mime: "image/webp", caption: "😺", extra: ["sticker": 1])
        XCTAssertEqual(ChatMessagePreview.parts(for: emoji), .init(kind: nil, words: "😺"))
        XCTAssertEqual(ChatMessagePreview.text(for: emoji), "😺")
        let named = media("image", name: "1.webp", mime: "image/webp", caption: "happy cat", extra: ["sticker": 1])
        XCTAssertEqual(ChatMessagePreview.parts(for: named).words, "Sticker")
        let bare = media("image", name: "1.webp", mime: "image/webp", extra: ["sticker": 1, "is_outgoing": true])
        XCTAssertEqual(ChatMessagePreview.text(for: bare), "You: Sticker")
    }

    func testOneEmoji() {
        for emoji in ["😺", "👍🏽", "👨‍👩‍👧", "❤️", "#️⃣"] {
            XCTAssertTrue(ChatMessagePreview.isOneEmoji(emoji), emoji)
        }
        for text in ["", "1", "a", "😺😺", "hi 😺"] {
            XCTAssertFalse(ChatMessagePreview.isOneEmoji(text), text)
        }
    }

    func testWordsAndSeveralFilesHaveNoGlyph() {
        let words = TackyMessage(["timestamp": 1, "content": ["type": "text", "body": "hello\nthere"]])
        XCTAssertEqual(ChatMessagePreview.parts(for: words), .init(kind: nil, words: "hello there"))
        let two = TackyMessage(["timestamp": 1, "content": ["type": "media", "attachments": [
            ["url": "https://x/a.jpg", "type": "image"], ["url": "https://x/b.jpg", "type": "image"]
        ]]])
        XCTAssertNil(ChatMessagePreview.kind(of: two))
        XCTAssertEqual(ChatMessagePreview.parts(for: two).words, "2 attachments")
        let gone = media("image", extra: ["retracted": true])
        XCTAssertNil(ChatMessagePreview.kind(of: gone))
    }

    func testAForwardIsMarkedNotWorded() {
        let parts = ChatMessagePreview.parts(for: media("image", extra: ["forward_author": "Jaan"]))
        XCTAssertTrue(parts.forwarded)
        XCTAssertEqual(parts.words, "Picture")
        XCTAssertEqual(ChatMessagePreview.text(for: media("image", extra: ["forward_author": "Jaan"])), "Forwarded: Photo")
    }

    func testARoomMateIsLedByTheirNick() {
        let row = media("image", extra: ["from_jid": "room@muc.example/ann"])
        XCTAssertEqual(ChatMessagePreview.parts(for: row, groupchat: true).lead, "ann")
        XCTAssertEqual(ChatMessagePreview.parts(for: row).lead, "")
    }
}
