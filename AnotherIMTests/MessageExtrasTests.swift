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
        try await api.messageSetCaption(account, chat: "bob@x", timestamp: 7, caption: "")
        XCTAssertEqual(transport.last("message", "set_caption")?.args, ["acc": .string(account), "chat": "bob@x", "timestamp": 7, "caption": ""])

        let revisions = try await api.messageRevisions(account, chat: "bob@x", timestamp: 7)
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

    func testLastSeenIsRelativeWithinADay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hourAgo = ContactInfoViewModel.seenText(now.addingTimeInterval(-3600), now: now)
        let weekAgo = ContactInfoViewModel.seenText(now.addingTimeInterval(-7 * 86400), now: now)
        XCTAssertNotEqual(hourAgo, weekAgo)
        XCTAssertEqual(weekAgo, now.addingTimeInterval(-7 * 86400).formatted(date: .abbreviated, time: .shortened))
    }
}
