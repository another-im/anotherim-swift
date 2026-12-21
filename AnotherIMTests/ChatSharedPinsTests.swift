import XCTest
@testable import AnotherIM

private func pin(_ id: String, row: String = "", timestamp: Int64 = 0, at: Int64 = 1) -> ChatPin {
    ChatPin(at: at, id: id, messageId: row, timestamp: timestamp)
}

/// pins for both or for everyone (https://ns.another.im/pin/0) beside the account's own
@MainActor
final class ChatSharedPinsTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "ann@example.org"

    /// anotherim-js pin-entries.ts `pinEntries`: both kinds as one list
    func testSharedAndOwnPinsAreOneListNewestPinnedFirstAMessagePinnedBothWaysOnce() throws {
        let own = [pin("a", row: "r1", timestamp: 1, at: 10), pin("b", row: "r2", timestamp: 2, at: 30)]
        let shared = [pin("x", row: "r2", timestamp: 2, at: 20), pin("y", row: "r3", timestamp: 3, at: 10)]
        XCTAssertEqual(ChatPinsModel.shown(own, shared: shared).map(\.id), ["x", "y", "a"], "r2 once, as shared; at a tie the shared first")

        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        model.set(own)
        model.setShared(shared)
        XCTAssertTrue(model.isShared(shared[0]))
        XCTAssertFalse(model.isShared(own[0]))
        XCTAssertEqual(model.current?.id, "y", "the pin just made is shown: r2 was pinned already")
        XCTAssertEqual(model.pinnedKeys.count, 3)
    }

    func testSharedPinsComeFromTheirEventForThisChatAlone() throws {
        let event = { (jid: String) in
            XMPPEvent(TackyEvent(module: "chats", name: "SharedPins", args: [
                "acc": .string(self.account), "jid": .string(jid),
                "pins": [["at": 5, "by": "ann@example.org", "id": "s1", "message_id": "r9", "own": false, "timestamp": 9]]
            ]))
        }
        let ours = event(chat)
        XCTAssertTrue(ChatPinsModel.wants(ours, owner: try BareJID(account), chatJID: chat))
        XCTAssertFalse(ChatPinsModel.wants(event("other@example.org"), owner: try BareJID(account), chatJID: chat))
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        model.handle(ours.kind)
        XCTAssertEqual(model.shared.map(\.id), ["s1"])
        XCTAssertEqual(model.current?.messageId, "r9")
    }

    /// libtacky says no event when a page shows that a message pinned in the clear came sealed
    func testHistoryLandedReadsTheSharedPinsAgainAndNothingElse() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in frame.method == "shared_pins" ? nil : .null }
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        await model.start(api: TackyAPI(backend: backend), runtime: nil)
        await waitUntil { transport.calls("chats", "shared_pins").count == 1 }
        transport.answer(try XCTUnwrap(transport.last("chats", "shared_pins")?.token), [
            ["at": 5, "by": "ann@example.org", "id": "s1", "message_id": "", "own": false, "timestamp": 0]
        ])
        await waitUntil { await MainActor.run { model.shared.count == 1 } }
        transport.clear()

        for _ in 0 ..< 3 { model.historyLanded() }
        await waitUntil { transport.calls("chats", "shared_pins").count == 1 }
        await settle()
        XCTAssertEqual(transport.sentMethods, ["chats shared_pins"], "one at a time, the own pins left alone")
        transport.answer(try XCTUnwrap(transport.last("chats", "shared_pins")?.token), [])
        await waitUntil { await MainActor.run { model.shared.isEmpty } }
        await waitUntil { transport.calls("chats", "shared_pins").count == 2 }
        transport.answer(try XCTUnwrap(transport.last("chats", "shared_pins")?.token), [])
        await settle()
        XCTAssertEqual(transport.calls("chats", "shared_pins").count, 2, "the two that landed meanwhile share one read")
    }

    func testASharedPinsRowThatGoesReadsTheListAgain() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            frame.method == "shared_pins" ? [["at": 5, "by": "ann@example.org", "id": "s1", "message_id": "r9", "own": false, "timestamp": 9]] : .null
        }
        let model = ChatPinsModel(owner: try BareJID(account), chatJID: chat)
        await model.start(api: TackyAPI(backend: backend), runtime: nil)
        await waitUntil { await MainActor.run { model.shared.count == 1 } }
        model.handle(.messageRemoved(jid: chat, timestamp: 9))
        await waitUntil { transport.calls("chats", "shared_pins").count == 2 }
    }

    func testTheBarsTitleNamesTheNewestThePreviousAndTheOlderByNumber() {
        XCTAssertEqual(ChatPinWords.title(count: 1, position: 0), "Pinned message")
        XCTAssertEqual(ChatPinWords.title(count: 2, position: 0), "Pinned message")
        XCTAssertEqual(ChatPinWords.title(count: 2, position: 1), "Previous pinned message")
        XCTAssertEqual(ChatPinWords.title(count: 3, position: 1), "Pinned message #2")
        XCTAssertEqual(ChatPinWords.title(count: 3, position: 2), "Pinned message #1")
    }

    func testASharedPinIsALineWhereItWasSetNamingWhoAndWhat() {
        let rows = [
            TackyMessage(["timestamp": 10_000_000, "id": "a", "body": "first words\nmore", "content": ["type": "text", "body": "first words\nmore"]]),
            TackyMessage(["timestamp": 30_000_000, "id": "b", "body": "later"])
        ]
        let theirs = ChatPin(at: 20, id: "x", messageId: "a", timestamp: 10_000_000, by: "bob@example.org")
        let mine = ChatPin(at: 40, id: "y", messageId: nil, timestamp: 0, own: true)
        let early = ChatPin(at: 5, id: "z", messageId: nil, timestamp: 0, by: "bob@example.org")
        let lines = ChatPinsModel.lines([theirs, mine, early], among: rows)
        XCTAssertEqual(lines.map(\.timestamp), [20_000_000, 40_000_000])
        XCTAssertTrue(lines.allSatisfy(\.isNotice))
        XCTAssertEqual(ChatNoticeItem(message: lines[0]).text(peerName: "Bob"), "Bob pinned “first words”")
        XCTAssertEqual(ChatNoticeItem(message: lines[1]).text(peerName: "Bob"), "You pinned a message")
        XCTAssertEqual(ChatPinsModel.pinnedTimestamp(of: lines[0]), 10_000_000)
        let room = ChatPin(at: 20, id: "x", messageId: nil, timestamp: 0, by: "anna")
        XCTAssertEqual(ChatNoticeItem(message: ChatPinsModel.lines([room], among: rows)[0]).text(peerName: "Club"), "anna pinned a message")
        let byStamp = ChatPin(at: 20, id: "s", messageId: "gone", timestamp: 10_000_000, by: "bob@example.org")
        XCTAssertEqual(ChatNoticeItem(message: ChatPinsModel.lines([byStamp], among: rows)[0]).text(peerName: "Bob"), "Bob pinned “first words”")
    }

    func testLinesAreMergedAmongTheRowsInTimeOrderARowFirstAtATie() {
        let rows = [10, 20, 30].map { TackyMessage(["timestamp": .number(Double($0)), "id": .string("r\($0)")]) }
        let lines = [35, 20, 5].map { TackyMessage(["timestamp": .number(Double($0))]) }
        let merged = ChatViewModel.merged(rows, lines)
        XCTAssertEqual(merged.map(\.timestamp), [5, 10, 20, 20, 30, 35])
        XCTAssertEqual(merged[2].rowID, "r20")
    }
}
