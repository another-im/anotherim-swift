import Foundation
import XCTest
@testable import AnotherIM

private func pin(_ id: String, row: String = "", timestamp: Int64 = 0, at: Int64 = 1) -> TackyTypes.PinnedMessage {
    TackyTypes.PinnedMessage(at: at, id: id, messageId: row, timestamp: timestamp)
}

private func pinJSON(_ id: String, row: String = "", timestamp: Int64 = 0) -> JSONValue {
    ["at": 1, "id": .string(id), "message_id": .string(row), "timestamp": .number(Double(timestamp))]
}

private func message(_ timestamp: Int64, id: String = "", body: String = "words", fields: [String: JSONValue] = [:]) -> TackyMessage {
    var all: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "id": .string(id), "content": ["type": "text", "body": .string(body)]]
    all.merge(fields) { $1 }
    return TackyMessage(.object(all))
}

/// The account's own pinned messages of a chat (ChatPins.swift, the
/// twin of anotherim-js state/pins.ts and views/pinned-bar.ts): the frames
/// that pin and unpin, the bar's order and count, the round of taps, and
/// which row events read the list again.
@MainActor
final class ChatPinsTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "ann@example.org"

    private func model(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> (ChatPinsModel, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(reply)
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        await model.start(api: TackyAPI(backend: backend), runtime: nil)
        // The opening read answered before the test acts.
        await waitUntil { transport.last("chats", "pinned_messages") != nil }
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

    func testPinAndUnpinNameTheRowByItsIdAndTakeTheAnsweredList() async throws {
        let (model, transport) = try await model { frame in
            switch "\(frame.module) \(frame.method)" {
            case "chats pinned_messages": return []
            case "chats pin_message": return [pinJSON("s1", row: "r1", timestamp: 5)]
            case "chats unpin_message": return []
            default: return .null
            }
        }
        let row = message(5, id: "r1")

        model.pin(row)
        await eventually { model.isPinned(row) }
        let pinned = try XCTUnwrap(transport.last("chats", "pin_message"))
        XCTAssertEqual(pinned.args, ["acc": .string(account), "jid": .string(chat), "id": "r1"])
        XCTAssertTrue(pinned.args["timestamp"].isNull)

        model.unpin(row)
        await eventually { !model.isPinned(row) }
        XCTAssertEqual(transport.last("chats", "unpin_message")?.args, ["acc": .string(account), "jid": .string(chat), "id": "r1"])
    }

    func testARowWithoutAnIdIsPinnedByItsStamp() async throws {
        let (model, transport) = try await model { _ in [] }
        model.pin(message(7))
        await waitUntil { transport.last("chats", "pin_message") != nil }
        XCTAssertEqual(transport.last("chats", "pin_message")?.args, ["acc": .string(account), "jid": .string(chat), "timestamp": 7])
    }

    func testARefusedPinIsSaidInTheChatsToast() async throws {
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.method == "pinned_messages" {
                transport?.answer(token, [])
            } else {
                transport?.fail(token, "item-not-found")
            }
        }
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        var said: [String] = []
        model.onError = { said.append($0) }
        await model.start(api: TackyAPI(backend: backend), runtime: nil)

        model.pin(message(5, id: "r1"))
        await eventually { said == ["The message could not be pinned."] }
        model.unpin(message(5, id: "r1"))
        await eventually { said.last == "The message could not be unpinned." }
    }

    func testTheListIsReadWhenTheChatOpens() async throws {
        let (model, transport) = try await model { frame in
            frame.method == "pinned_messages" ? [pinJSON("s1", row: "r1", timestamp: 5)] : .null
        }
        await eventually { model.pins.count == 1 }
        XCTAssertEqual(transport.last("chats", "pinned_messages")?.args, ["acc": .string(account), "jid": .string(chat)])
    }

    func testTheStoredRowIsReadFromTheStoreAlone() async throws {
        let (model, transport) = try await model { frame in
            switch frame.method {
            case "pinned_messages": return []
            case "goto": return ["anchor": 5, "messages": [message(5, id: "r1", body: "far back").raw]]
            default: return .null
            }
        }
        let far = pin("s1", row: "r1", timestamp: 5)
        model.set([far])
        XCTAssertEqual(model.row(for: far, window: []), .loading)
        await model.loadRow(far)
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [])), "far back")
        let goto = try XCTUnwrap(transport.last("message", "goto"))
        XCTAssertEqual(goto.args["limit"], 1)
        XCTAssertEqual(goto.args["source"], "local")
        XCTAssertEqual(goto.args["date"], 5)
        // The window's own row is the newer: it wins over the one kept.
        XCTAssertEqual(ChatPinsModel.preview(model.row(for: far, window: [message(5, id: "r1", body: "edited")])), "edited")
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

    func testATombstoneOrACallCannotBePinned() {
        XCTAssertTrue(ChatPinsModel.canPin(message(1, id: "r1")))
        XCTAssertFalse(ChatPinsModel.canPin(message(1, id: "r1", fields: ["retracted": true])))
        XCTAssertFalse(ChatPinsModel.canPin(TackyMessage(["timestamp": 1, "id": "r1", "content": ["type": "call"]])))
    }

    // MARK: - Events

    func testThePinnedMessagesEventIsDecoded() throws {
        let event = TackyEvent(module: "chats", name: "<PinnedMessages>", args: [
            "acc": .string(account), "jid": .string(chat), "pins": [pinJSON("s1", row: "r1", timestamp: 5)]
        ])
        guard case .pinnedMessages(let changed) = XMPPEvent(event).kind else {
            return XCTFail("not decoded: \(XMPPEvent(event).kind)")
        }
        XCTAssertEqual(changed.jid, chat)
        XCTAssertEqual(changed.pins?.first?.messageId, "r1")
        XCTAssertEqual(changed.pins?.first?.timestamp, 5)
        XCTAssertTrue(ChatPinsModel.wants(XMPPEvent(event), owner: try BareJID(account), chatJID: chat))
        XCTAssertFalse(ChatPinsModel.wants(XMPPEvent(event), owner: try BareJID(account), chatJID: "bob@example.org"))
    }

    func testTheEventReplacesTheList() throws {
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        let changed = TackyTypes.ChatsPinnedMessagesEvent(acc: account, jid: chat, pins: [pin("s1", row: "r1", timestamp: 5)])
        model.handle(.pinnedMessages(changed))
        XCTAssertTrue(model.isPinned(message(5, id: "r1")))
        XCTAssertFalse(model.isPinned(message(6, id: "r2")))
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
        let (model, transport) = try await model { frame in
            frame.method == "pinned_messages" ? [pinJSON("s1", row: "r1", timestamp: 5)] : .null
        }
        await eventually { model.pins.count == 1 }
        let reads = transport.calls("chats", "pinned_messages").count
        model.handle(.messageConfirmed(jid: chat, timestamp: 5, newTimestamp: 9, serverStatus: "sent"))
        await waitUntil { transport.calls("chats", "pinned_messages").count == reads + 1 }
        model.handle(.messageCleared(jid: ""))
        await waitUntil { transport.calls("chats", "pinned_messages").count == reads + 2 }
    }
}
