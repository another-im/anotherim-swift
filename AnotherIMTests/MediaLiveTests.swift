import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// `MediaClient.live`: a gallery page and the counts through `message
/// media`, the bytes through the conversation's client.
@MainActor
final class MediaLiveTests: XCTestCase {
    private let alice = ChatID(account: "me@example.org", jid: "alice@example.org")

    private func client(_ env: AppEnvironment) -> MediaClient {
        let context = LiveConversations(env)
        return MediaClient.live(env, context: context, conversation: ConversationClient.live(env, context: context))
    }

    func testAPageIsTheKindsRowsBeforeAStamp() async throws {
        let answers = Answers()
        answers["message media"] = [
            ["timestamp": 12, "content": ["type": "text", "body": "https://example.org"]],
            ["timestamp": 10, "content": ["type": "text", "body": "https://example.net"]]
        ]
        let (env, transport, _) = try await liveEnvironment(answers)
        let media = client(env)

        let page = try await media.page(alice, .links, 42)
        XCTAssertEqual(page.map(\.key), [12, 10])
        XCTAssertEqual(page.first?.body, "https://example.org")
        let args = transport.args("message", "media")
        XCTAssertEqual(args["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(args["kind"].stringValue, "link")
        XCTAssertEqual(args["before"].int64Value, 42)

        answers.refuse("message media", "item-not-found")
        do {
            _ = try await media.page(alice, .media, nil)
            XCTFail("a refused page throws")
        } catch {
            XCTAssertEqual(error as? XMPPError, XMPPError(.backend, "item-not-found"))
        }
    }

    func testTheCountsAreEveryKindsZeroWhenUnsaid() async throws {
        let answers = Answers()
        answers["message media_counts"] = ["media": 3, "file": 1, "sticker": 9]
        let (env, transport, _) = try await liveEnvironment(answers)
        let media = client(env)

        let counts = await media.counts(alice)
        XCTAssertEqual(counts, [.media: 3, .files: 1, .voice: 0, .links: 0])
        XCTAssertEqual(transport.args("message", "media_counts")["chat"].stringValue, "alice@example.org")

        answers.refuse("message media_counts")
        let none = await media.counts(alice)
        XCTAssertEqual(none, [.media: 0, .files: 0, .voice: 0, .links: 0])
    }

    func testTheBytesAreTheConversationsOwn() async throws {
        let answers = Answers()
        answers["message media"] = [["timestamp": 12, "content": ["type": "text", "body": "no file"]]]
        let (env, _, _) = try await liveEnvironment(answers)
        let media = client(env)
        let items = try await media.page(alice, .media, nil)
        let item = try XCTUnwrap(items.first)

        let state = await media.media(alice, item, 0)
        XCTAssertEqual(state, .remote, "no file at that index")
        await media.fetchMedia(alice, item, 0)
        let changes = Collected(media.mediaChanges(alice, item, 0))
        await settle()
        XCTAssertTrue(changes.values.isEmpty, "no file, no changes")
        changes.stop()
    }
}
