@testable import AnotherIM
import XCTest

final class NotifyLevelTests: XCTestCase {
    private func entry(_ fields: [String: JSONValue]) -> ChatEntry {
        var row: [String: JSONValue] = ["jid": "bob@example.org"]
        for (key, value) in fields { row[key] = value }
        return ChatEntry(.object(row))
    }

    func testTheLevelIsReadOffTheRow() {
        XCTAssertEqual(ChatNotifyLevel(entry: entry([:])), .all)
        XCTAssertEqual(ChatNotifyLevel(entry: entry(["muted": true, "muted_until": "never"])), .off)
        XCTAssertEqual(ChatNotifyLevel(entry: entry(["quiet": true])), .quiet)
        // a mute wins over quiet
        XCTAssertEqual(ChatNotifyLevel(entry: entry(["quiet": true, "muted": true, "muted_until": "never"])), .off)
        let room: [String: JSONValue] = ["jid": "club@conf.example.org?join", "groupchat": true]
        XCTAssertEqual(ChatNotifyLevel(entry: entry(room.merging(["muted": true, "muted_until": "never", "notify": "mentions"]) { $1 })), .mentions)
        XCTAssertEqual(ChatNotifyLevel(entry: entry(room.merging(["muted": true, "muted_until": "never", "notify": "none"]) { $1 })), .off)
        XCTAssertEqual(ChatNotifyLevel(entry: entry(room.merging(["notify": "all"]) { $1 })), .all)
        // a mute whose end passed is over
        XCTAssertEqual(ChatNotifyLevel(entry: entry(["muted": true, "muted_until": "2001-01-01T00:00:00Z"])), .all)
    }

    @MainActor
    func testEachChoiceSendsItsCall() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let owner = try BareJID("me@example.org")
        await MuteActions.apply(.quiet, api: api, owner: owner, jid: "bob@example.org")
        XCTAssertEqual(transport.last("notify", "set")?.args["quiet"], 1)
        XCTAssertEqual(transport.last("notify", "set")?.args["muted"], "0")
        await MuteActions.apply(.all, api: api, owner: owner, jid: "bob@example.org")
        XCTAssertEqual(transport.last("notify", "set")?.args["quiet"], 0)
        await MuteActions.apply(.mentions, api: api, owner: owner, jid: "club@conf.example.org?join")
        XCTAssertNotNil(transport.last("chats", "unmute"))
        let day = try XCTUnwrap(MuteChoice.all.first { $0.id == "1d" })
        await MuteActions.apply(.off(day), api: api, owner: owner, jid: "club@conf.example.org?join")
        XCTAssertEqual(transport.last("chats", "mute")?.args["mentions"], 0)
        XCTAssertEqual(transport.last("chats", "mute")?.args["until"], 86_400)
        await MuteActions.apply(.off(day), api: api, owner: owner, jid: "bob@example.org")
        XCTAssertTrue(transport.last("chats", "mute")?.args["mentions"].isNull ?? false)
    }
}
