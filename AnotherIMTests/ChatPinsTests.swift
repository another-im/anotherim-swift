import Foundation
import XCTest
@testable import AnotherIM

private func pin(_ id: String, row: String = "", timestamp: Int64 = 0, at: Int64 = 1) -> ChatPin {
    ChatPin(at: at, id: id, messageId: row, timestamp: timestamp)
}

private let pinsKey = "pins/ann@example.org"

/// The answers of a sync store that holds `stored` under the chat's pins key, and of a history
/// that finds each of `rows` by the id it is keyed by here (`message goto_reply`).
private func store(_ stored: [JSONValue], rows: [String: TackyMessage] = [:]) -> @Sendable (FakeTransport.SentFrame) -> JSONValue? {
    { frame in
        switch "\(frame.module) \(frame.method)" {
        case "sync list":
            let entry: JSONValue = ["exists": true, "key": .string(pinsKey), "ns": "shared", "ts": 3, "value": .string(JSONValue.array(stored).serialized())]
            return ["entries": .array(stored.isEmpty ? [] : [entry]), "more": false]

        case "sync set", "sync delete":
            return ["exists": .bool(frame.method == "set"), "key": frame.args["key"], "ns": "shared", "ts": 9]

        case "message goto_reply":
            guard let row = rows[frame.args["reply_id"].stringValue] else { return ["anchor": 0, "messages": []] }
            return ["anchor": .number(Double(row.timestamp)), "messages": [row.raw]]

        case "message goto":
            let stamp = frame.args["date"].int64Value
            return ["anchor": .number(Double(stamp)), "messages": .array(rows.values.map(\.raw).filter { $0["timestamp"].int64Value == stamp })]

        default:
            return .null
        }
    }
}

private func message(_ timestamp: Int64, id: String = "", body: String = "words", fields: [String: JSONValue] = [:]) -> TackyMessage {
    var all: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "id": .string(id), "content": ["type": "text", "body": .string(body)]]
    all.merge(fields) { $1 }
    return TackyMessage(.object(all))
}

/// The account's own pinned messages of a chat (ChatPins.swift, the
/// twin of anotherim-js state/pins.ts and views/pinned-bar.ts): what a pin
/// and an unpin write to the account's sync store, the bar's order and
/// count, the round of taps, and which row events read the list again.
@MainActor
final class ChatPinsTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "ann@example.org"

    private func model(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> (ChatPinsModel, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(reply)
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        let api = TackyAPI(backend: backend)
        await model.start(api: api, sync: SyncStore(runtime: nil, api: api), runtime: nil)
        // The opening read answered before the test acts.
        await waitUntil { transport.last("sync", "list") != nil }
        await settle()
        return (model, transport)
    }

    private func eventually(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while clock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("the condition did not hold", file: file, line: line)
    }

    // MARK: - Keys

    func testARowIsNamedByItsIdElseByItsStamp() {
        XCTAssertEqual(TackyMessageKey(message(5, id: "r1")), .id("r1"))
        XCTAssertEqual(TackyMessageKey(message(5)), .timestamp(5))
        XCTAssertNil(TackyMessageKey(message(0)))
        // A pin names the row by `message_id`; neither while it is not stored here.
        XCTAssertEqual(TackyMessageKey(pin("s1", row: "r1", timestamp: 5)), .id("r1"))
        XCTAssertEqual(TackyMessageKey(pin("s1", timestamp: 5)), .timestamp(5))
        XCTAssertNil(TackyMessageKey(pin("s1")))
    }

    // MARK: - Frames

    // MARK: - The store's rules

    func testAPinNamesItsMessageByTheIdsEveryDeviceFindsItBy() {
        let row = message(5, id: "r1", fields: ["server_id": "s1", "origin_id": "o1", "own_id": "w1"])
        XCTAssertEqual(ChatPinStore.ids(of: row, in: chat), ["s1", "o1", "w1"])
        XCTAssertEqual(ChatPinStore.ids(of: message(5, fields: ["origin_id": "o1", "own_id": "o1"]), in: chat), ["o1"])
        // In a room the room's stanza-id alone, else our own id: an origin-id is the occupant's to choose.
        XCTAssertEqual(ChatPinStore.ids(of: row, in: "room@muc.example.org?join"), ["s1"])
        XCTAssertEqual(ChatPinStore.ids(of: message(5, fields: ["origin_id": "o1", "own_id": "w1"]), in: "room@muc.example.org?join"), ["w1"])
        XCTAssertEqual(ChatPinStore.ids(of: message(5, id: "r1"), in: chat), [])
    }

    func testThePinsAreKeptAsIdAtAndAlsoInPinOrder() throws {
        let row = message(5, fields: ["server_id": "s2", "origin_id": "o2"])
        let list = try XCTUnwrap(ChatPinStore.pinning(row, in: chat, to: [pin("s1", at: 10)], at: Date(timeIntervalSince1970: 20)))
        XCTAssertEqual(ChatPinStore.value(list).serialized(), #"[{"at":10,"id":"s1"},{"also":["o2"],"at":20,"id":"s2"}]"#)
        XCTAssertEqual(ChatPinStore.stored(#"[{"at":10,"id":"s1"},{"at":3},{"also":["o2",""],"at":20,"id":"s2"}]"#).map(\.id), ["s1", "s2"])
        XCTAssertEqual(ChatPinStore.stored(#"[{"also":["o2",""],"at":20,"id":"s2"}]"#).first?.also, ["o2"])
        XCTAssertEqual(ChatPinStore.stored("not json"), [])
        // Pinned already, by any id it goes by: the list as it was.
        XCTAssertEqual(ChatPinStore.pinning(message(5, fields: ["origin_id": "o2"]), in: chat, to: list, at: Date()), list)
        XCTAssertNil(ChatPinStore.pinning(message(5, id: "r1"), in: chat, to: list, at: Date()), "no id to pin it by")
    }

    func testAnUnpinTakesThePinsThisDeviceFoundTheRowByAndThoseNamingItsIds() {
        var other = pin("s9")
        other.also = ["o2"]
        let list = [pin("s1"), other, pin("s3")]
        XCTAssertEqual(ChatPinStore.unpinning(message(5, fields: ["origin_id": "o2"]), here: [], in: chat, from: list).map(\.id), ["s1", "s3"])
        XCTAssertEqual(ChatPinStore.unpinning(nil, here: ["s3"], in: chat, from: list).map(\.id), ["s1", "s9"])
        // In a room a pin is matched by its first id alone.
        XCTAssertEqual(ChatPinStore.unpinning(message(5, fields: ["server_id": "o2"]), here: [], in: "room@muc.example.org?join", from: list).count, 3)
    }

    func testASecretChatIsATelegramOneByItsAddressAndAnOTROneByItsRow() {
        XCTAssertTrue(SecretChat.isSecret(jid: "42+e2e-7@telegram.example.org", kind: nil))
        XCTAssertTrue(SecretChat.isSecret(jid: "42@telegram.example.org/e2e--7", kind: nil))
        XCTAssertTrue(SecretChat.isSecret(jid: "ann@example.org/phone", kind: "secret"))
        XCTAssertFalse(SecretChat.isSecret(jid: "room@muc.example.org/nick", kind: "chat"), "a room's private chat")
        XCTAssertFalse(SecretChat.isSecret(jid: "ann@example.org", kind: "secret"))
    }

    // MARK: - Frames

    func testPinAndUnpinWriteTheChatsKeyInTheSyncStore() async throws {
        let row = message(5, id: "r1", fields: ["server_id": "s1", "origin_id": "o1"])
        let (model, transport) = try await model(store([], rows: ["s1": row]))

        model.pin(row)
        await eventually { model.isPinned(row) }
        // the store takes the change before it sends it
        await waitUntil { transport.last("sync", "set") != nil }
        let written = try XCTUnwrap(transport.last("sync", "set"))
        XCTAssertEqual(written.args["acc"], .string(account))
        XCTAssertEqual(written.args["ns"], "shared")
        XCTAssertEqual(written.args["key"], .string(pinsKey))
        let kept = try JSONValue.parse(written.args["value"].stringValue)
        XCTAssertEqual(kept.arrayValue.count, 1)
        XCTAssertEqual(kept[0]["id"], "s1")
        XCTAssertEqual(kept[0]["also"], ["o1"])
        XCTAssertGreaterThan(kept[0]["at"].int64Value, 1_700_000_000)
        XCTAssertEqual(transport.last("message", "goto_reply")?.args, ["acc": .string(account), "chat": .string(chat), "reply_id": "s1", "limit": 1])

        model.unpin(row)
        await eventually { !model.isPinned(row) }
        await waitUntil { transport.last("sync", "delete") != nil }
        XCTAssertEqual(transport.last("sync", "delete")?.args, ["acc": .string(account), "ns": "shared", "key": .string(pinsKey)])
    }

    /// A row with none of the ids a pin names a message by cannot be pinned:
    /// nothing goes out and the toast says so.
    func testARowWithoutAnIdIsNotPinned() async throws {
        let (model, transport) = try await model(store([]))
        var said: [String] = []
        model.onError = { said.append($0) }
        model.pin(message(7))
        await eventually { said == ["The message could not be pinned"] }
        XCTAssertNil(transport.last("sync", "set"))
    }

    func testARefusedPinIsSaidInTheChatsToast() async throws {
        let rows = ["s1": message(5, id: "r1", fields: ["server_id": "s1"])]
        let answers = store([["id": "s1", "at": 1]], rows: rows)
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.module == "sync", frame.method != "list" {
                transport?.fail(token, "TACKY SYNC FULL")
            } else if let answer = answers(frame) {
                transport?.answer(token, answer)
            }
        }
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        var said: [String] = []
        model.onError = { said.append($0) }
        let api = TackyAPI(backend: backend)
        await model.start(api: api, sync: SyncStore(runtime: nil, api: api), runtime: nil)
        await eventually { model.pins.count == 1 }

        model.pin(message(6, id: "r2", fields: ["server_id": "s2"]))
        await eventually { said == ["The message could not be pinned"] }
        model.unpin(message(5, id: "r1", fields: ["server_id": "s1"]))
        await eventually { said.last == "The message could not be unpinned" }
        await eventually { model.pins.count == 1 }
    }

    func testTheListIsReadWhenTheChatOpensAndEachPinLookedUpByItsIds() async throws {
        let stored: [JSONValue] = [["id": "s1", "at": 1], ["id": "gone", "at": 2, "also": ["o2"]]]
        let (model, transport) = try await model(store(stored, rows: ["o2": message(7, id: "r2")]))
        await eventually { model.pins.count == 2 }
        XCTAssertEqual(transport.last("sync", "list")?.args, ["acc": .string(account), "ns": "shared", "max": 500])
        XCTAssertNil(TackyMessageKey(model.pins[0]), "not stored here")
        XCTAssertEqual(model.pins[1].messageId, "r2")
        XCTAssertEqual(model.pins[1].timestamp, 7)
        XCTAssertEqual(model.shown.map(\.id), ["gone"])
    }

    func testASecretChatsPinsStayInThisDevicesSettings() async throws {
        let row = message(5, id: "r1", fields: ["server_id": "s1"])
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(store([], rows: ["s1": row]))
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        model.isSecret = { true }
        let api = TackyAPI(backend: backend)
        await model.start(api: api, sync: SyncStore(runtime: nil, api: api), runtime: nil)
        await settle()

        model.pin(row)
        await eventually { transport.last("setting", "set") != nil }
        let kept = try XCTUnwrap(transport.last("setting", "set"))
        XCTAssertEqual(kept.args["key"], "secret_pins")
        let map = try JSONValue.parse(kept.args["value"].stringValue)
        XCTAssertEqual(map["\(account)\u{1F}\(chat)"][0]["id"], "s1")
        XCTAssertNil(transport.last("sync", "set"))
    }

    func testTheStoredRowIsReadFromTheStoreAlone() async throws {
        let (model, transport) = try await model(store([], rows: ["s1": message(5, id: "r1", body: "far back")]))
        let far = pin("s1", row: "r1", timestamp: 5)
        model.set([far])
        XCTAssertEqual(model.row(for: far, window: [:]), .loading)
        await model.loadRow(far)
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [:])), "far back")
        let goto = try XCTUnwrap(transport.last("message", "goto"))
        XCTAssertEqual(goto.args["limit"], 1)
        XCTAssertEqual(goto.args["source"], "local")
        XCTAssertEqual(goto.args["date"], 5)
        // The window's own row is the newer: it wins over the one kept.
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [.id("r1"): message(5, id: "r1", body: "edited")])), "edited")
    }

    // MARK: - The bar

    func testTheBarShowsTheNewestPinFirstAndLeavesOutPinsNotStoredHere() {
        let list = [pin("a", row: "r1", timestamp: 1), pin("b"), pin("c", row: "r3", timestamp: 3)]
        XCTAssertEqual(ChatPinsModel.shown(list).map(\.id), ["c", "a"])
    }

    func testEachTapGoesToThePinBeforeRoundAndRound() throws {
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        model.set([pin("a", row: "r1", timestamp: 1), pin("b"), pin("c", row: "r3", timestamp: 3)])
        XCTAssertEqual(model.shown.count, 2)
        XCTAssertEqual(model.current?.id, "c")
        model.advance()
        XCTAssertEqual(model.current?.id, "a")
        model.advance()
        XCTAssertEqual(model.current?.id, "c")

        // A new pin is the one shown; another going keeps it; the shown one going starts again from the newest.
        model.advance()
        model.set([pin("a", row: "r1", timestamp: 1), pin("c", row: "r3", timestamp: 3), pin("d", row: "r4", timestamp: 4)])
        XCTAssertEqual(model.current?.id, "d")
        model.advance()
        model.set([pin("c", row: "r3", timestamp: 3), pin("d", row: "r4", timestamp: 4)])
        XCTAssertEqual(model.current?.id, "c")
        model.set([pin("d", row: "r4", timestamp: 4)])
        XCTAssertEqual(model.current?.id, "d")
        model.set([])
        XCTAssertNil(model.current)
    }

    func testThePreviewIsTheWordsElseAttachment() {
        XCTAssertEqual(ChatPinsModel.preview(.stored(message(1, body: "two\nlines"))), "two lines")
        let file = TackyMessage(["timestamp": 1, "content": ["type": "media", "caption": ""]])
        XCTAssertEqual(ChatPinsModel.preview(.stored(file)), "Attachment")
        XCTAssertEqual(ChatPinsModel.preview(.stored(message(1, fields: ["retracted": true]))), String(localized: .chatMessageDeleted))
        XCTAssertEqual(ChatPinsModel.preview(.missing), "A message further up")
        XCTAssertEqual(ChatPinsModel.preview(.loading), "")
    }

    func testATombstoneOrACallCannotBePinned() {
        XCTAssertTrue(ChatPinsModel.canPin(message(1, id: "r1")))
        XCTAssertFalse(ChatPinsModel.canPin(message(1, id: "r1", fields: ["retracted": true])))
        XCTAssertFalse(ChatPinsModel.canPin(TackyMessage(["timestamp": 1, "id": "r1", "content": ["type": "call"]])))
    }

    // MARK: - Events

    func testAChangeOfTheChatsKeyOnAnotherDeviceReplacesTheList() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(store([], rows: ["s1": message(5, id: "r1")]))
        let api = TackyAPI(backend: backend)
        let sync = SyncStore(runtime: nil, api: api)
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        await model.start(api: api, sync: sync, runtime: nil)
        await waitUntil { transport.last("sync", "list") != nil }
        await settle()

        let changed: TackyArgs = ["acc": .string(account), "ns": "shared", "key": .string(pinsKey), "remote": true]
        sync.handle(XMPPEvent(TackyEvent(module: "sync", name: "<Changed>", args: .object(changed.merging(["value": #"[{"id":"s1","at":1}]"#, "ts": 4]) { $1 }))))
        await eventually { model.isPinned(message(5, id: "r1")) }
        XCTAssertFalse(model.isPinned(message(6, id: "r2")))

        sync.handle(XMPPEvent(TackyEvent(module: "sync", name: "<Changed>", args: .object(changed.merging(["deleted": true, "ts": 5]) { $1 }))))
        XCTAssertTrue(model.pins.isEmpty)
    }

    func testRowsThatMoveOrGoMakeTheListStale() {
        let list = [pin("s1", row: "r1", timestamp: 5), pin("s2")]
        // A send confirmed under a new stamp; one confirmed in place is not.
        XCTAssertTrue(ChatPinsModel.isStale(list, after: .messageConfirmed(jid: chat, timestamp: 5, newTimestamp: 9, serverStatus: "sent")))
        XCTAssertFalse(ChatPinsModel.isStale(list, after: .messageConfirmed(jid: chat, timestamp: 5, newTimestamp: 5, serverStatus: "sent")))
        XCTAssertTrue(ChatPinsModel.isStale(list, after: .messageRemoved(jid: chat, timestamp: 5)))
        XCTAssertFalse(ChatPinsModel.isStale(list, after: .messageRemoved(jid: chat, timestamp: 6)))
        XCTAssertTrue(ChatPinsModel.isStale(list, after: .messageDeleted(jid: chat, ids: ["r1"])))
        XCTAssertFalse(ChatPinsModel.isStale(list, after: .messageDeleted(jid: chat, ids: ["r2"])))
        // The message an unresolved pin names arriving, by any of its ids.
        XCTAssertTrue(ChatPinsModel.isStale(list, after: .messageNew(jid: chat, message: message(8, fields: ["origin_id": "s2"]))))
        XCTAssertFalse(ChatPinsModel.isStale(list, after: .messageNew(jid: chat, message: message(8, fields: ["origin_id": "other"]))))
        XCTAssertFalse(ChatPinsModel.isStale([], after: .messageRemoved(jid: chat, timestamp: 5)))
    }

    func testAMovedRowReadsTheListAgain() async throws {
        let (model, transport) = try await model(store([["id": "s1", "at": 1]], rows: ["s1": message(5, id: "r1")]))
        await eventually { model.pins.count == 1 }
        let reads = transport.calls("message", "goto_reply").count
        model.handle(.messageConfirmed(jid: chat, timestamp: 5, newTimestamp: 9, serverStatus: "sent"))
        await waitUntil { transport.calls("message", "goto_reply").count == reads + 1 }
        model.handle(.messageCleared(jid: ""))
        await waitUntil { transport.calls("message", "goto_reply").count == reads + 2 }
    }

    func testAnExpiryNamingNoStampReadsTheListAgain() {
        // `message Expired` with its optional `timestamp` left out comes as Removed of 0.
        XCTAssertTrue(ChatPinsModel.isStale([pin("s1", row: "r1", timestamp: 5)], after: .messageRemoved(jid: chat, timestamp: 0)))
        XCTAssertEqual(ChatPinsModel.named([pin("s1", row: "r1", timestamp: 5)], by: .messageRemoved(jid: chat, timestamp: 0)), [.id("r1")])
    }

    // MARK: - The kept rows

    /// A model whose store answers each stamp with its row, and the list with a pin `s<n>` for each of the first `pinned` rows.
    private func keptRows(_ rows: [TackyMessage], pinned: Int = 0) async throws -> ChatPinsModel {
        var byPin: [String: TackyMessage] = [:]
        for (index, row) in rows.enumerated() {
            byPin["s\(index + 1)"] = row
        }
        let stored: [JSONValue] = (0 ..< pinned).map { ["id": .string("s\($0 + 1)"), "at": 1] }
        let (model, _) = try await model(store(stored, rows: byPin))
        return model
    }

    func testAnEditOrARetractionIsWrittenIntoTheKeptRow() async throws {
        let model = try await keptRows([message(5, id: "r1", body: "far back")])
        let far = pin("s1", row: "r1", timestamp: 5)
        model.set([far])
        await model.loadRow(far)
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [:])), "far back")

        model.handle(.messageEdited(jid: chat, message: message(5, id: "r1", body: "said again")))
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [:])), "said again")
        model.handle(.messageRetracted(jid: chat, timestamp: 5, moderatedBy: "", reason: ""))
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [:])), String(localized: .chatMessageDeleted))
        let edited = XMPPEvent(TackyEvent(module: "message", name: "<Edited>", args: ["acc": .string(account), "jid": .string(chat), "message": message(5).raw]))
        XCTAssertTrue(ChatPinsModel.wants(edited, owner: try BareJID(account), chatJID: chat))
    }

    func testOnlyTheRowAnEventMovesIsReadAgain() async throws {
        let model = try await keptRows([message(5, id: "r1", body: "first"), message(7, id: "r2", body: "second")], pinned: 2)
        let first = pin("s1", row: "r1", timestamp: 5)
        let second = pin("s2", row: "r2", timestamp: 7)
        model.set([first, second])
        await model.loadRow(first)
        await model.loadRow(second)
        let before = model.rowRead(second, window: [:])

        // The second confirmed under the server's stamp: its row alone goes,
        // and the bar's read for it runs again.
        model.handle(.messageConfirmed(jid: chat, timestamp: 7, newTimestamp: 9, serverStatus: "sent"))
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: first, window: [:])), "first")
        XCTAssertTrue(model.needsRow(second, window: [:]))
        XCTAssertNotEqual(model.rowRead(second, window: [:]), before)
        XCTAssertFalse(model.needsRow(second, window: [.id("r2"): message(9, id: "r2")]), "the window holds it")
        // The list read again (answered as it was) before the bar reads the row.
        await settle()

        // The list read again at the new stamp: the row read there.
        await model.loadRow(second)
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: second, window: [:])), "second")
        let moved = pin("s2", row: "r2", timestamp: 9)
        model.set([first, moved])
        XCTAssertTrue(model.needsRow(moved, window: [:]), "read at a stamp the pin no longer carries")
        XCTAssertFalse(model.needsRow(first, window: [:]))
    }

    func testAClearedHistoryReadsEveryKeptRowAgain() async throws {
        let model = try await keptRows([message(5, id: "r1", body: "first")])
        let first = pin("s1", row: "r1", timestamp: 5)
        model.set([first])
        await model.loadRow(first)
        let before = model.rowRead(first, window: [:])
        model.handle(.messageCleared(jid: chat))
        XCTAssertTrue(model.needsRow(first, window: [:]))
        XCTAssertNotEqual(model.rowRead(first, window: [:]), before)
    }
}

extension ChatPinsTests {
    /// a store that could not be read is no empty list: a pin then is refused, not written as a list of one over the rest
    func testAPinIsNotWrittenOverAListThatCouldNotBeRead() async throws {
        let answers = store([["id": "s1", "at": 1]])
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.module == "sync", frame.method == "list" {
                transport?.fail(token, "the store is not open")
            } else if let answer = answers(frame) {
                transport?.answer(token, answer)
            }
        }
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        var said: [String] = []
        model.onError = { said.append($0) }
        let api = TackyAPI(backend: backend)
        await model.start(api: api, sync: SyncStore(runtime: nil, api: api), runtime: nil)
        model.pin(message(6, id: "r2", fields: ["server_id": "s2"]))
        await eventually { said == ["The message could not be pinned"] }
        XCTAssertNil(transport.last("sync", "set"))
    }
}
