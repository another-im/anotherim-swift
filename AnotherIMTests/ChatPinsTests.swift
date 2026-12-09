import Foundation
import XCTest
@testable import AnotherIM

private func pin(_ id: String, row: String = "", timestamp: Int64 = 0, at: Int64 = 1) -> ChatPin {
    ChatPin(at: at, id: id, messageId: row, timestamp: timestamp)
}

private func message(_ timestamp: Int64, id: String = "", body: String = "words", fields: [String: JSONValue] = [:]) -> TackyMessage {
    var all: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "id": .string(id), "content": ["type": "text", "body": .string(body)]]
    all.merge(fields) { $1 }
    return TackyMessage(.object(all))
}

/// The account's own pinned messages of a chat (ChatPins.swift, the
/// twin of anotherim-js state/pins.ts and views/pinned-bar.ts): the bar's
/// order and count, the round of taps, and which row events read the list
/// again. libtacky 1.3 keeps no pins for the app until the sync store is
/// read, so nothing can be pinned.
@MainActor
final class ChatPinsTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "ann@example.org"

    private func model(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> (ChatPinsModel, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(reply)
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        await model.start(api: TackyAPI(backend: backend), runtime: nil)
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

    // MARK: - Actions

    func testAPinIsRefusedInTheChatsToastAndNothingIsSent() async throws {
        let (backend, transport) = try await makeBackend()
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        var said: [String] = []
        model.onError = { said.append($0) }
        await model.start(api: TackyAPI(backend: backend), runtime: nil)

        model.pin(message(5, id: "r1"))
        model.unpin(message(5, id: "r1"))
        XCTAssertEqual(said, ["The message could not be unpinned"])
        await settle()
        XCTAssertTrue(transport.calls("chats", "pin_message").isEmpty)
        XCTAssertTrue(model.pins.isEmpty)
    }

    func testTheStoredRowIsReadFromTheStoreAlone() async throws {
        let (model, transport) = try await model { frame in
            switch frame.method {
            case "goto": return ["anchor": 5, "messages": [message(5, id: "r1", body: "far back").raw]]
            default: return .null
            }
        }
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

        // A new pin keeps the one shown; unpinning it starts again from the newest.
        model.advance()
        model.set([pin("a", row: "r1", timestamp: 1), pin("c", row: "r3", timestamp: 3), pin("d", row: "r4", timestamp: 4)])
        XCTAssertEqual(model.current?.id, "a")
        model.set([pin("c", row: "r3", timestamp: 3), pin("d", row: "r4", timestamp: 4)])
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

    func testNothingCanBePinned() {
        XCTAssertFalse(ChatPinsModel.canPin(message(1, id: "r1")))
        XCTAssertFalse(ChatPinsModel.canPin(message(1, id: "r1", fields: ["retracted": true])))
        XCTAssertFalse(ChatPinsModel.canPin(TackyMessage(["timestamp": 1, "id": "r1", "content": ["type": "call"]])))
    }

    // MARK: - Events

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

    func testAnExpiryNamingNoStampReadsTheListAgain() {
        // `message Expired` with its optional `timestamp` left out comes as Removed of 0.
        XCTAssertTrue(ChatPinsModel.isStale([pin("s1", row: "r1", timestamp: 5)], after: .messageRemoved(jid: chat, timestamp: 0)))
        XCTAssertEqual(ChatPinsModel.named([pin("s1", row: "r1", timestamp: 5)], by: .messageRemoved(jid: chat, timestamp: 0)), [.id("r1")])
    }

    // MARK: - The kept rows

    /// A model whose store answers each stamp with its row.
    private func keptRows(_ rows: [TackyMessage]) async throws -> ChatPinsModel {
        let raws = rows.map(\.raw)
        let (model, _) = try await model { frame in
            switch frame.method {
            case "goto":
                let stamp = frame.args["date"].int64Value
                return ["anchor": .number(Double(stamp)), "messages": .array(raws.filter { $0["timestamp"].int64Value == stamp })]

            default:
                return .null
            }
        }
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
        let model = try await keptRows([message(5, id: "r1", body: "first"), message(7, id: "r2", body: "second")])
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
