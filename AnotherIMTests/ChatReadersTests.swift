import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// Who read a room and its rows' readers, after anotherim-js
/// (state/readers.ts, views/room-views.ts, message-row.ts `newestRead`).
@MainActor
final class ChatReadersTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "room@muc.example.org?join"
    private let base: Int64 = 1_760_000_000_000_000

    private func reader(_ key: String, nick: String = "", jid: String = "", at offset: Int64) -> TackyTypes.MessageReader {
        TackyTypes.MessageReader(nick: nick, readAt: 0, reader: key, realJid: jid, timestamp: base + offset)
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
        XCTAssertEqual(ChatReadersModel.readBy(nil, timestamp: base), .none, "not read yet: no readers")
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

    // MARK: - A room's rows (Telegram's ticks, room-views.ts)

    private func roomMarks(_ messages: [TackyMessage], readers: [ChatRoomReader]) -> ChatRowMarks {
        var marks = ChatRowMarks(isRoom: true)
        marks.set(items: ChatScreenLayout.buildItems(messages, isGroupChat: true))
        marks.set(readers: readers)
        return marks
    }

    private let three = [
        ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1_760_000_000_000_003, nick: "Ann"),
        ChatRoomReader(reader: "occ:b", name: "Bob", timestamp: 1_760_000_000_000_002, nick: "Bob", realJid: "bob@example.org"),
        ChatRoomReader(reader: "occ:c", name: "Cy", timestamp: 1_760_000_000_000_001, nick: "Cy")
    ]

    func testEveryReadRowOfOursInARoomCarriesItsReaders() {
        let marks = roomMarks([row(1), row(2), row(3), row(4, remote: "")], readers: three)
        let rows = configs(marks.rows)
        XCTAssertEqual(rows.map(\.readBy.count), [3, 2, 1, 0], "a reader of a later message read every one before it")
        XCTAssertEqual(rows[1].readBy.names, ["Ann", "Bob"], "newest read first")
        XCTAssertEqual(rows[1].readBy.readers.last?.realJid, "bob@example.org")
    }

    func testARoomHasNoEye() {
        let marks = roomMarks([row(1), row(2)], readers: three)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false, false])
    }

    func testOnlyOurSettledRowsCountReaders() {
        let failed = TackyMessage([
            "timestamp": .number(Double(base)), "is_outgoing": true, "from_jid": .string(account),
            "server_status": "failed", "remote_status": "", "content": ["type": "text", "body": "x"]
        ])
        let marks = roomMarks([failed, row(1, outgoing: false), row(2, remote: "")], readers: three)
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [0, 0, 2], "a failed send and theirs: none")
    }

    func testAReaderMovingOnRecountsTheRows() {
        var marks = roomMarks([row(1), row(2)], readers: [ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: base + 1)])
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [1, 0])
        marks.set(readers: [
            ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: base + 2),
            ChatRoomReader(reader: "occ:b", name: "Bob", timestamp: base + 1)
        ])
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [2, 1])
    }

    func testReadersNotReadYetLeaveThePairAlone() {
        var marks = ChatRowMarks(isRoom: true)
        marks.set(items: ChatScreenLayout.buildItems([row(1)], isGroupChat: true))
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none])
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false])
    }

    func testReadReceiptsOffCountNoReaders() {
        var marks = roomMarks([row(1)], readers: three)
        marks.set(counting: false)
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none])
        marks.set(counting: true)
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [3])
    }

    func testTheModelKeepsTheNickAndTheRealJID() throws {
        let readers = try model()
        readers.set([reader("occ:b", nick: "Bob", jid: "bob@example.org", at: 1)])
        XCTAssertEqual(readers.readers?.first?.nick, "Bob")
        XCTAssertEqual(readers.readers?.first?.realJid, "bob@example.org")
    }

    // MARK: - The views line and the readers' page

    func testTheViewsLineShowsThreeFacesAtMost() {
        let five = (1 ... 5).map { ChatRoomReader(reader: "occ:\($0)", name: "P\($0)", timestamp: base + Int64($0)) }
        let readBy = ChatReadersModel.readBy(five, timestamp: base)
        XCTAssertEqual(readBy.count, 5)
        XCTAssertEqual(readBy.faces.map(\.name), ["P1", "P2", "P3"])
        XCTAssertEqual(ChatReadBy.none.faces, [])
    }

    func testTheReadPairSaysWhoReadIt() {
        let readBy = ChatReadersModel.readBy(three, timestamp: base + 2)
        XCTAssertEqual(SharedMessageDeliveryIndicator(delivery: .read, readBy: readBy).spokenLabel, readBy.title)
        XCTAssertEqual(SharedMessageDeliveryIndicator(delivery: .read).spokenLabel, MessageDelivery.read.accessibilityLabel)
        XCTAssertEqual(SharedMessageDeliveryIndicator(delivery: .sent, readBy: readBy).spokenLabel, MessageDelivery.sent.accessibilityLabel)
    }

    func testAReadersRowShowsTheRealJIDWhereItIsNotTheName() {
        XCTAssertEqual(ChatRoomReadersPage.subtitle(of: three[1]), "bob@example.org")
        XCTAssertNil(ChatRoomReadersPage.subtitle(of: three[0]))
        XCTAssertNil(ChatRoomReadersPage.subtitle(of: ChatRoomReader(reader: "jid:x", name: "x@example.org", timestamp: 1, realJid: "x@example.org")))
    }

    func testAReadersRowOpensTheirCard() {
        let both = ChatRoomReader(reader: "occ:b", name: "Bob", timestamp: 1, nick: "Bob", realJid: "bob@example.org/phone")
        XCTAssertEqual(ChatRoomReadersPage.card(for: both, present: true).nick, "Bob", "in the room: by the nick")
        XCTAssertNil(ChatRoomReadersPage.card(for: both, present: true).memberJID)
        XCTAssertEqual(ChatRoomReadersPage.card(for: both, present: false).nick, "", "gone: by the real JID")
        XCTAssertEqual(ChatRoomReadersPage.card(for: both, present: false).memberJID, "bob@example.org")
        let nickOnly = ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1, nick: "Ann")
        XCTAssertEqual(ChatRoomReadersPage.card(for: nickOnly, present: false).nick, "Ann")
    }

    // MARK: - A 1:1 chat's eye

    func testAOneToOneEyeStaysAlone() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1), row(2)]))
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false, true])
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none, .none])
    }

    func testReadReceiptsOffDrawNoEye() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1)]))
        marks.set(counting: false)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false])
        marks.set(counting: true)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [true])
    }
}
