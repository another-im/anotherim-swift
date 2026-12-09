@testable import AnotherIM
import XCTest

@MainActor
final class ChatSearchTests: XCTestCase {
    private func row(_ stamp: Int64) -> JSONValue {
        [
            "timestamp": .number(Double(stamp)), "id": .string("r\(stamp)"), "body": "norm",
            "content": ["type": "text", "body": "the norm", "matches": [["offset": 4, "length": 4]]]
        ]
    }

    private func model(_ api: TackyAPI) throws -> (ChatSearchModel, Shown) {
        let search = ChatSearchModel(owner: try BareJID("me@example.org"), chat: "bob@example.org", api: { api })
        let shown = Shown()
        search.show = { shown.stamps.append($0) }
        return (search, shown)
    }

    final class Shown {
        var stamps: [Int64] = []
    }

    func testStepsDownTheHitsAndReadsTheNextPagePastTheirEnd() async throws {
        let (backend, transport) = try await makeBackend()
        let first: JSONValue = ["messages": .array([row(30), row(20)]), "last": 20, "complete": false]
        let second: JSONValue = ["messages": .array([row(10)]), "last": 0, "complete": true]
        transport.answerRequests { $0.args["before"].isNull ? first : second }
        let (search, shown) = try model(TackyAPI(backend: backend))
        search.open()
        search.query = "norm"
        search.run()
        await waitUntil { await MainActor.run { search.index == 0 } }
        XCTAssertEqual(shown.stamps, [30])
        XCTAssertEqual(search.position, "1 of 2+")
        XCTAssertEqual(search.marked, ChatSearchMark(timestamp: 30, ranges: [4..<8]))
        XCTAssertFalse(search.hasNewer)
        search.older()
        XCTAssertEqual(shown.stamps, [30, 20])
        search.older()
        await waitUntil { await MainActor.run { search.index == 2 } }
        XCTAssertEqual(transport.last("message", "search")?.args["before"], 20)
        XCTAssertEqual(shown.stamps, [30, 20, 10])
        XCTAssertEqual(search.position, "3 of 3")
        XCTAssertFalse(search.hasOlder)
        search.newer()
        XCTAssertEqual(shown.stamps.last, 20)
    }

    func testServerAsksTheArchiveOnlyForAFirstPageAndOnlyWhereItCanSearch() async throws {
        let (backend, transport) = try await makeBackend()
        let first: JSONValue = ["messages": .array([row(30)]), "last": 30, "complete": false]
        let second: JSONValue = ["messages": .array([row(10)]), "last": 0, "complete": true]
        transport.answerRequests { frame in
            if frame.method == "fulltext_supported" { return true }
            return frame.args["before"].isNull ? first : second
        }
        let (search, _) = try model(TackyAPI(backend: backend))
        search.open()
        await waitUntil { await MainActor.run { search.remoteAvailable } }
        search.query = "norm"
        search.run()
        await waitUntil { await MainActor.run { search.index == 0 } }
        XCTAssertEqual(transport.last("message", "search")?.args["source"], "local")
        search.toggleServer()
        await waitUntil { await MainActor.run { search.index == 0 && !search.isSearching } }
        XCTAssertEqual(transport.last("message", "search")?.args["source"], "both")
        search.older()
        await waitUntil { await MainActor.run { search.index == 1 } }
        XCTAssertEqual(transport.last("message", "search")?.args["source"], "local")
        search.close()
        XCTAssertTrue(search.server)
        XCTAssertFalse(search.remoteAvailable)
    }

    func testNothingFoundSaysSoAndCloseForgetsTheQuery() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in ["messages": .array([]), "last": 0, "complete": true] }
        let (search, shown) = try model(TackyAPI(backend: backend))
        search.open()
        search.query = "nothing"
        search.run()
        await waitUntil { await MainActor.run { search.position != nil } }
        XCTAssertEqual(search.position, "No results")
        XCTAssertTrue(shown.stamps.isEmpty)
        XCTAssertNil(search.marked)
        search.close()
        XCTAssertFalse(search.isOpen)
        XCTAssertEqual(search.query, "")
        XCTAssertNil(search.position)
    }

    func testTheHitShownGetsItsMatchedWordsAndNoOtherRow() {
        let config = ChatMessageContainerItem.Config(
            senderDisplayName: "", showsSenderName: false, showsAvatar: false, reservesAvatarSpace: false, isHighlighted: false
        )
        let items: [ChatScreenItem] = [10, 20].map { stamp in
            .message(ChatMessageContainerItem(message: TackyMessage(["timestamp": .number(Double(stamp)), "body": "norm"]), config: config))
        }
        let rows = ChatRowMarks.apply(to: items, pinned: [], picked: nil, searchMark: ChatSearchMark(timestamp: 20, ranges: [0..<4]))
        let matches = rows.compactMap { item -> [Range<Int>]? in
            if case .message(let container) = item { return container.config.searchMatches }
            return nil
        }
        XCTAssertEqual(matches, [[], [0..<4]])
    }
}
