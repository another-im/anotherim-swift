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

    /// libtacky's `chats unmute` leaves a room that is not muted as it is
    @MainActor
    func testARoomOnEveryMessageGoesToMentionsOnly() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let owner = try BareJID("me@example.org")
        let room = "club@conf.example.org?join"
        await MuteActions.apply(.all, api: api, owner: owner, jid: room)
        await MuteActions.apply(.mentions, api: api, owner: owner, jid: room)
        await MuteActions.setLevel(.all, api: api, owner: owner, jid: room)
        await MuteActions.setLevel(.mentions, api: api, owner: owner, jid: room)
        XCTAssertEqual(transport.calls("notify", "set").map { $0.args["muted"] }, ["0", "1", "0", "1"])
        XCTAssertTrue(transport.calls("chats", "unmute").isEmpty)
        // the row as the backend sends it then: muted with no end, mentions through
        let row = entry(["jid": .string(room), "groupchat": true, "muted": "1", "muted_until": "", "notify": "mentions"])
        XCTAssertEqual(ChatNotifyLevel(entry: row), .mentions)
        XCTAssertNil(row.muteEnd)
    }

    /// libtacky holds the level from before the mute; All messages from Group info is a level of its own
    @MainActor
    func testUnmuteGoesBackAndAllMessagesDoesNot() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let owner = try BareJID("me@example.org")
        transport.answerRequests { _ in ["muted": false, "mentions": true, "source": "own"] }
        for jid in ["club@conf.example.org?join", "bob@example.org"] {
            transport.clear()
            await MuteActions.unmute(api: api, owner: owner, jid: jid)
            XCTAssertEqual(transport.last("chats", "unmute")?.args, ["acc": "me@example.org", "jid": .string(jid)])
            XCTAssertNil(transport.last("notify", "set"))
        }
        transport.clear()
        await MuteActions.setLevel(.all, api: api, owner: owner, jid: "club@conf.example.org?join")
        XCTAssertEqual(transport.last("notify", "set")?.args["muted"], "0")
        XCTAssertNil(transport.last("chats", "unmute"))
    }

    /// a room with no level of its own before the mute, silent by its bookmark after it
    @MainActor
    func testARoomItsBookmarkKeepsSilentComesBackToMentions() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let owner = try BareJID("me@example.org")
        transport.answerRequests { _ in ["muted": true, "mentions": false, "source": "bookmark"] }
        await MuteActions.unmute(api: api, owner: owner, jid: "club@conf.example.org?join")
        XCTAssertEqual(
            transport.last("notify", "set")?.args,
            ["acc": "me@example.org", "chat": "club@conf.example.org?join", "muted": "1", "mentions": 1, "until": ""]
        )
        // back on mentions only, its default: nothing more to say
        transport.clear()
        transport.answerRequests { _ in ["muted": true, "mentions": true, "source": "default"] }
        await MuteActions.unmute(api: api, owner: owner, jid: "club@conf.example.org?join")
        XCTAssertNil(transport.last("notify", "set"))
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
        XCTAssertEqual(
            transport.last("notify", "set")?.args,
            ["acc": "me@example.org", "chat": "club@conf.example.org?join", "muted": "1", "mentions": 1, "until": ""]
        )
        let day = try XCTUnwrap(MuteChoice.all.first { $0.id == "1d" })
        await MuteActions.apply(.off(day), api: api, owner: owner, jid: "club@conf.example.org?join")
        XCTAssertEqual(transport.last("chats", "mute")?.args["mentions"], 0)
        XCTAssertEqual(transport.last("chats", "mute")?.args["until"], 86_400)
        await MuteActions.apply(.off(day), api: api, owner: owner, jid: "bob@example.org")
        XCTAssertTrue(transport.last("chats", "mute")?.args["mentions"].isNull ?? false)
    }
}
