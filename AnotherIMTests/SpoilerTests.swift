@testable import AnotherIM
import XCTest

/// XEP-0382 spoilers (libtacky 1.3.10): the words and the files stay out of every preview and quote, and the
/// composer sends one with its hint.
final class SpoilerTests: XCTestCase {
    private func row(_ extra: [String: JSONValue]) -> TackyMessage {
        var fields: [String: JSONValue] = ["id": "m1", "timestamp": 5, "body": "the butler did it"]
        fields.merge(extra) { _, new in new }
        return TackyMessage(.object(fields))
    }

    func testThePreviewShowsTheHintNeverTheWords() {
        let hinted = row(["spoiler": true, "spoiler_hint": "the ending"])
        XCTAssertTrue(hinted.spoiler)
        XCTAssertEqual(ChatMessagePreview.text(for: hinted), "Spoiler: the ending")
        XCTAssertEqual(ChatMessagePreview.parts(for: hinted).words, "Spoiler: the ending")
        XCTAssertEqual(ChatMessagePreview.text(for: row(["spoiler": true])), "Spoiler")
    }

    func testAPictureUnderASpoilerHasNoGlyphOfItsKind() {
        let picture = row(["spoiler": true, "body": "", "content": ["type": "media", "attachments": [["type": "image", "url": "https://x/a.jpg"]]]])
        XCTAssertNil(ChatMessagePreview.kind(of: picture))
        XCTAssertEqual(ChatMessagePreview.parts(for: picture).words, "Spoiler")
    }

    func testAWithdrawnSpoilerIsATombstone() {
        XCTAssertFalse(row(["spoiler": true, "retracted": true]).spoiler)
    }

    @MainActor
    func testAQuoteOfASpoilerHasItsOwnGlyphAndWord() {
        XCTAssertEqual(ChatReplyPreview.kindPreview("spoiler")?.icon, "eye.slash")
        XCTAssertEqual(ChatReplyPreview.kindPreview("spoiler")?.label, "Spoiler")
        XCTAssertEqual(ChatMessagePreview.spoilerWord(" the ending "), "Spoiler: the ending")
        XCTAssertEqual(ChatMessagePreview.spoilerWord(""), "Spoiler")
    }

    @MainActor
    func testTheComposerSendsASpoilerWithItsHint() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in 1 }
        let api = TackyAPI(backend: backend)
        try await api.messageSend("me@example.org", chat: "bob@example.org", body: "the butler", options: ChatSendOptions(spoiler: "the ending"), linkPreview: nil)
        XCTAssertEqual(transport.last("message", "send")?.args["spoiler"], 1)
        XCTAssertEqual(transport.last("message", "send")?.args["spoiler_hint"], "the ending")
        try await api.messageSend("me@example.org", chat: "bob@example.org", body: "the butler", options: ChatSendOptions(spoiler: ""), linkPreview: nil)
        XCTAssertEqual(transport.last("message", "send")?.args["spoiler"], 1)
        XCTAssertEqual(transport.last("message", "send")?.args["spoiler_hint"], JSONValue.null)
        try await api.messageSend("me@example.org", chat: "bob@example.org", body: "plain", linkPreview: nil)
        XCTAssertEqual(transport.last("message", "send")?.args["spoiler"], JSONValue.null)
    }
}
