import Foundation
import XCTest
@testable import AnotherIM

/// What came over from anotherim-js on libtacky 1.1.5: sending without
/// sound, a file's caption edited, a message's edit history, and a
/// contact's last seen (XEP-0012), as the API sends them.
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

        let last = try await api.rosterLastActivity(account, jid: "bob@x")
        XCTAssertEqual(last.seconds, 90)
        XCTAssertEqual(transport.last("roster", "last_activity")?.args, ["acc": .string(account), "jid": "bob@x"])
    }
}
