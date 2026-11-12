import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// Who read a room and the count after the eye, after anotherim-js
/// (state/readers.ts, chat-view.ts `#readBy`, message-row.ts `newestRead`).
@MainActor
final class ChatReadersTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "room@muc.example.org?join"
    private let base: Int64 = 1_760_000_000_000_000

    private func reader(_ key: String, nick: String = "", jid: String = "", at offset: Int64) -> TackyTypes.MessageReader {
        TackyTypes.MessageReader(nick: nick, reader: key, realJid: jid, timestamp: base + offset)
    }

    private func moved(_ key: String, nick: String, jid: String = "", at offset: Int64) -> TackyEvent {
        TackyEvent(module: "message", name: "<Readers>", args: [
            "acc": .string(account), "jid": .string(chat), "reader": .string(key),
            "nick": .string(nick), "real_jid": .string(jid), "timestamp": .number(Double(base + offset))
        ])
    }

    private func model() throws -> ChatReadersModel {
        ChatReadersModel(owner: try BareJID(account), chatJID: chat)
    }

    private func row(_ offset: Int64, remote: String = "read", outgoing: Bool = true) -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(base + offset)), "is_outgoing": .bool(outgoing),
            "from_jid": .string(outgoing ? account : "room@muc.example.org/ann"),
            "server_status": "", "remote_status": .string(remote), "content": ["type": "text", "body": "x"]
        ])
    }

    private func configs(_ items: [ChatScreenItem]) -> [ChatMessageContainerItem.Config] {
        items.compactMap { if case .message(let container) = $0 { return container.config } else { return nil } }
    }

    // MARK: - The count and the names

    func testAMessageIsReadByEveryoneWhoReadItOrLater() throws {
        let readers = try model()
        readers.set([reader("occ:a", nick: "Ann", at: 5), reader("occ:b", nick: "Bob", at: 3), reader("occ:c", nick: "Cy", at: 1)])
        XCTAssertEqual(ChatReadersModel.readBy(readers.readers, timestamp: base + 3).names, ["Ann", "Bob"])
        XCTAssertEqual(ChatReadersModel.readBy(readers.readers, timestamp: base + 1).count, 3)
        XCTAssertEqual(ChatReadersModel.readBy(readers.readers, timestamp: base + 6), .none)
        XCTAssertEqual(ChatReadersModel.readBy(nil, timestamp: base), .none, "not read yet: the eye alone")
    }

    func testANameIsTheNickElseTheRealJIDElseTheKey() {
        XCTAssertEqual(ChatReadersModel.plainName(reader("occ:a", nick: "Ann", jid: "ann@example.org", at: 1)), "Ann")
        XCTAssertEqual(ChatReadersModel.plainName(reader("jid:ann@example.org", jid: "ann@example.org", at: 1)), "ann@example.org")
        XCTAssertEqual(ChatReadersModel.plainName(reader("occ:a", at: 1)), "occ:a")
    }

    func testTheModelsNamerNamesTheReaders() throws {
        let readers = try model()
        readers.name = { $0.nick.isEmpty ? "Ann Roster" : $0.nick }
        readers.set([reader("jid:ann@example.org", jid: "ann@example.org", at: 1)])
        XCTAssertEqual(readers.readers?.map(\.name), ["Ann Roster"])
    }

    func testOurOwnDevicesAreNoReaders() throws {
        let readers = try model()
        readers.set([reader("jid:me@example.org", nick: "me", jid: "Me@example.org", at: 5), reader("occ:b", nick: "Bob", at: 3)])
        XCTAssertEqual(readers.readers?.map(\.name), ["Bob"])
        readers.handle(XMPPEvent(moved("jid:me@example.org", nick: "me", jid: account, at: 9)).kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.map(\.name), ["Bob"])
    }

    // MARK: - Live

    func testTheEventIsDecodedAndPickedForThisRoomAlone() throws {
        let event = XMPPEvent(moved("occ:a", nick: "Ann", at: 4))
        guard case .messageReaders(let changed) = event.kind else { return XCTFail("not decoded: \(event.kind)") }
        XCTAssertEqual(changed.reader, "occ:a")
        XCTAssertEqual(changed.timestamp, base + 4)
        XCTAssertTrue(ChatReadersModel.wants(event, owner: try BareJID(account), chatJID: chat))
        XCTAssertTrue(ChatReadersModel.wants(event, owner: try BareJID(account), chatJID: "room@muc.example.org"))
        XCTAssertFalse(ChatReadersModel.wants(event, owner: try BareJID(account), chatJID: "other@muc.example.org?join"))
        XCTAssertFalse(ChatReadersModel.wants(event, owner: try BareJID("you@example.org"), chatJID: chat))
        XCTAssertFalse(ChatViewModel.wants(event, owner: try BareJID(account), chatJID: chat), "the history is not woken for it")
    }

    func testAMoveTakesTheReadersOldPlace() throws {
        let readers = try model()
        readers.set([reader("occ:a", nick: "Ann", at: 5), reader("occ:b", nick: "Bob", at: 3)])
        readers.handle(XMPPEvent(moved("occ:b", nick: "Bobby", at: 7)).kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.map(\.name), ["Bobby", "Ann"], "one entry a reader, newest read first")
        readers.handle(XMPPEvent(moved("occ:c", nick: "Cy", at: 6)).kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.map(\.name), ["Bobby", "Cy", "Ann"])
        readers.handle(XMPPEvent(moved("occ:a", nick: "Ann", at: 2)).kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.map(\.timestamp).last, base + 5, "a read point never goes back")
    }

    func testAMoveBeforeTheListIsReadWaitsForIt() throws {
        let readers = try model()
        readers.handle(XMPPEvent(moved("occ:a", nick: "Ann", at: 5)).kind)
        readers.flush()
        XCTAssertNil(readers.readers, "a room not read yet is read whole")
    }

    func testABurstOfMarkersIsDrawnOnce() async throws {
        let readers = try model()
        readers.set([reader("occ:a", nick: "Ann", at: 1)])
        var publishes = 0
        let watch = readers.objectWillChange.sink { _ in publishes += 1 }
        defer { watch.cancel() }
        for index in 0 ..< 300 {
            readers.handle(XMPPEvent(moved("occ:\(index % 100)", nick: "P\(index % 100)", at: Int64(10 + index))).kind)
        }
        XCTAssertEqual(publishes, 0, "held for the burst")
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while readers.readers?.count != 101, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        print("readers burst: 300 markers, \(publishes) publishes")
        XCTAssertEqual(publishes, 1, "one sort and one redraw for the lot")
        XCTAssertEqual(readers.readers?.first?.timestamp, base + 309, "newest read first")
        XCTAssertEqual(readers.readers?.last?.name, "Ann")
    }

    func testAnAnswerKeepsTheFurtherReadPoint() {
        let list = [reader("occ:a", nick: "Ann", at: 5)]
        XCTAssertEqual(ChatReadersModel.merged(list, with: reader("occ:a", nick: "Ann", at: 3)), list)
        XCTAssertEqual(ChatReadersModel.merged(list, with: reader("occ:a", nick: "Ann", at: 8)).map(\.timestamp), [base + 8])
    }

    // MARK: - The eye's row

    func testTheEyesRowCarriesItsReaders() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1), row(2), row(3, remote: "delivered")], isGroupChat: true))
        marks.set(readers: [
            ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: base + 3),
            ChatRoomReader(reader: "occ:b", name: "Bob", timestamp: base + 2),
            ChatRoomReader(reader: "occ:c", name: "Cy", timestamp: base + 1)
        ])
        let rows = configs(marks.rows)
        XCTAssertEqual(rows.map(\.isReadHere), [false, true, false])
        XCTAssertEqual(rows.map(\.readBy.count), [0, 2, 0], "only the eye's row counts")
        XCTAssertEqual(rows[1].readBy.names, ["Ann", "Bob"])
    }

    func testAReaderMovingOnRecountsTheEyesRow() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1), row(2)], isGroupChat: true))
        marks.set(readers: [ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: base + 2)])
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [0, 1])
        marks.set(readers: [
            ChatRoomReader(reader: "occ:b", name: "Bob", timestamp: base + 2),
            ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: base + 2)
        ])
        XCTAssertEqual(configs(marks.rows)[1].readBy.names, ["Bob", "Ann"])
    }

    func testAOneToOneEyeStaysAlone() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1)]))
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [true])
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none])
    }

    func testReadReceiptsOffDrawNoEye() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1)], isGroupChat: true))
        marks.set(readers: [ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: base + 1)])
        marks.set(counting: false)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false])
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none])
        marks.set(counting: true)
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [1])
    }
}
