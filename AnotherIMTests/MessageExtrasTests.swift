import Foundation
import XCTest
@testable import AnotherIM

/// What came over from anotherim-js on libtacky 1.1.5: sending without
/// sound, a file's caption edited, a message's edit history, and a
/// contact's last seen (XEP-0012).
@MainActor
final class MessageExtrasTests: XCTestCase {
    private let account = "me@example.org"

    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    func testSilentIsSentOnlyWhenAsked() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in 1 }
        try await api.messageSend(account, chat: "bob@x", body: "hi")
        XCTAssertTrue(transport.last("message", "send")?.args["silent"].isNull ?? false)
        try await api.messageSend(account, chat: "bob@x", body: "hi", silent: true)
        XCTAssertEqual(transport.last("message", "send")?.args["silent"], 1)
    }

    func testFramesAndReplies() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { frame in
            switch frame.method {
            case "revisions": return [["kind": "original", "body": "helo", "encryption": "", "timestamp": 1, "attachments": []],
                ["kind": "edit", "body": "hello", "encryption": "", "timestamp": 2, "attachments": []]]

            case "last_activity": return ["seconds": 90, "status": "bye"]
            default: return ""
            }
        }
        try await api.messageSetCaption(account, chat: "bob@x", id: "r7", caption: "")
        XCTAssertEqual(transport.last("message", "set_caption")?.args, ["acc": .string(account), "chat": "bob@x", "id": "r7", "caption": ""])

        let revisions = try await api.messageRevisions(account, chat: "bob@x", id: "r7")
        XCTAssertEqual(revisions.map(\.body), ["helo", "hello"])
        XCTAssertEqual(MessageHistorySheet.label(revisions[0], first: true), "Original")
        XCTAssertEqual(MessageHistorySheet.label(revisions[1], first: false), "Edited")

        let last = try await api.rosterLastActivity(account, jid: "bob@x")
        XCTAssertEqual(last.seconds, 90)
        XCTAssertEqual(transport.last("roster", "last_activity")?.args, ["acc": .string(account), "jid": "bob@x"])
    }

    func testARetractionReadsAsOneAndAFileFormByItsNames() {
        let retract = TackyTypes.MessageRevision(attachments: [], body: "", encryption: "", kind: "retract", timestamp: 3)
        XCTAssertEqual(MessageHistorySheet.label(retract, first: false), "Retracted")
        XCTAssertEqual(MessageHistorySheet.text(retract), "Message retracted")
        let file = TackyTypes.MessageRevision(attachments: [["name": "a.jpg"], ["name": "b.png"]], body: "", encryption: "", kind: "original", timestamp: 1)
        XCTAssertEqual(MessageHistorySheet.text(file), "a.jpg, b.png")
    }

    func testAFileIsCaptionedAndASticker() {
        func media(kind: String) -> TackyMessage {
            TackyMessage(["timestamp": 1, "is_outgoing": true,
                "content": ["type": "media", "caption": "", "attachments": [["url": "https://x/a", "kind": .string(kind)]]]])
        }
        XCTAssertTrue(media(kind: "").isCaptioned)
        XCTAssertFalse(media(kind: "sticker").isCaptioned)
        XCTAssertFalse(TackyMessage(["timestamp": 1, "content": ["type": "text", "body": "hi"]]).isCaptioned)
        XCTAssertTrue(TackyMessage(["timestamp": 1, "has_history": true]).hasHistory)
    }

    /// OMEMO 0.3 leaves a file's name beside the ciphertext (`outside`), JET a direct file's (`name_unauthenticated`): the
    /// file's second line says so, but not over its progress or a failure
    func testANameAServerCouldHaveChangedIsNoted() {
        func file(_ fields: [String: JSONValue], name: String = "plan.pdf", size: Double = 2_400_000) -> TackyAttachment {
            TackyAttachment(.object(["url": "https://x/a", "name": .string(name), "size": .number(size)].merging(fields) { $1 }))
        }
        XCTAssertFalse(file([:]).nameUnconfirmed)
        XCTAssertTrue(file(["outside": true]).nameUnconfirmed)
        XCTAssertTrue(file(["name_unauthenticated": 1]).nameUnconfirmed)

        let here = AttachmentState.loaded(fileURL: URL(fileURLWithPath: "/tmp/a"), previewURL: nil)
        func row(_ attachment: TackyAttachment, _ state: AttachmentState) -> String {
            ChatFileRow(attachment: attachment, state: state, isOutgoing: false) {}.subtitle
        }
        let size = AttachmentFormatting.byteCount(2_400_000)
        XCTAssertEqual(row(file([:]), .notLoaded), size)
        for state in [.notLoaded, here] {
            XCTAssertEqual(row(file(["outside": true]), state), size + " · Name unconfirmed")
        }
        XCTAssertEqual(row(file(["outside": true], size: 0), .notLoaded), "Tap to load · Name unconfirmed")
        for state in [AttachmentState.loading(fraction: 0.4), .failed("gone")] {
            XCTAssertEqual(row(file(["outside": true]), state), row(file([:]), state))
        }

        func sound(_ attachment: TackyAttachment, _ state: AttachmentState) -> String {
            ChatAudioBubble(attachment: attachment, state: state, isOutgoing: false, player: ChatAudioPlayer(), onLoad: {}, onCancel: {}).details
        }
        let song: [String: JSONValue] = ["type": "audio", "outside": true]
        XCTAssertEqual(sound(file(song), .notLoaded), size + " · Name unconfirmed")
        XCTAssertEqual(sound(file(song), here), "Name unconfirmed")
        XCTAssertEqual(sound(file(song), .failed("gone")), "")
        XCTAssertEqual(sound(file(song.merging(["kind": "voice"]) { $1 }), .notLoaded), size, "a voice note shows no name")
    }
}
