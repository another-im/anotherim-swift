import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// Who read a chat -- a room's occupants, a 1:1 chat's peer -- and its rows'
/// readers, after anotherim-js (state/readers.ts, views/room-views.ts).
@MainActor
final class ChatReadersTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "room@muc.example.org?join"
    private let base: Int64 = 1_760_000_000_000_000

    private func reader(_ key: String, nick: String = "", jid: String = "", at offset: Int64, readAt: Int64 = 0) -> TackyTypes.MessageReader {
        TackyTypes.MessageReader(nick: nick, readAt: readAt, reader: key, realJid: jid, timestamp: base + offset)
    }

    private func moved(_ key: String, nick: String, jid: String = "", at offset: Int64, in chat: String? = nil, readAt: Int64? = nil) -> TackyEvent {
        var args: [String: JSONValue] = [
            "acc": .string(account), "jid": .string(chat ?? self.chat), "reader": .string(key),
            "nick": .string(nick), "real_jid": .string(jid), "timestamp": .number(Double(base + offset))
        ]
        if let readAt { args["read_at"] = .number(Double(readAt)) }
        return TackyEvent(module: "message", name: "<Readers>", args: .object(args))
    }

    private func model(_ chat: String? = nil) throws -> ChatReadersModel {
        ChatReadersModel(owner: try BareJID(account), chatJID: chat ?? self.chat)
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
        var marks = ChatRowMarks()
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

    func testARowsReadersAreTheListsFirstFewAndEqualWhileTheyStayTheSame() {
        let row1 = ChatReadersModel.readBy(three, timestamp: 1_760_000_000_000_002)
        XCTAssertEqual(row1.readers, Array(three.prefix(2)))
        XCTAssertEqual(row1.faces, Array(three.prefix(2)))
        // a newcomer who read only later rows leaves an earlier row's readers as they were
        let dee = ChatRoomReader(reader: "occ:d", name: "Dee", timestamp: 1_760_000_000_000_000, nick: "Dee")
        XCTAssertEqual(ChatReadersModel.readBy(three + [dee], timestamp: 1_760_000_000_000_002), row1)
        XCTAssertNotEqual(ChatReadersModel.readBy(three + [dee], timestamp: 1_760_000_000_000_000), ChatReadersModel.readBy(three, timestamp: 1_760_000_000_000_000))
        let moved = [three[1], three[0], three[2]].enumerated().map { index, reader in
            ChatRoomReader(reader: reader.reader, name: reader.name, timestamp: 1_760_000_000_000_003 - Int64(index), nick: reader.nick, realJid: reader.realJid)
        }
        XCTAssertNotEqual(ChatReadersModel.readBy(moved, timestamp: 1_760_000_000_000_002), row1, "the same count, other readers")
        XCTAssertEqual(ChatReadersModel.readBy(three, timestamp: 1_760_000_000_000_004), .none)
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
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1)], isGroupChat: true))
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none])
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

    func testAReadersRowOpensTheirCard() {
        let both = ChatRoomReader(reader: "occ:b", name: "Bob", timestamp: 1, nick: "Bob", realJid: "bob@example.org/phone")
        XCTAssertEqual(ChatSeenList.card(for: both, present: true).nick, "Bob", "in the room: by the nick")
        XCTAssertNil(ChatSeenList.card(for: both, present: true).memberJID)
        XCTAssertEqual(ChatSeenList.card(for: both, present: false).nick, "", "gone: by the real JID")
        XCTAssertEqual(ChatSeenList.card(for: both, present: false).memberJID, "bob@example.org")
        let nickOnly = ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1, nick: "Ann")
        XCTAssertEqual(ChatSeenList.card(for: nickOnly, present: false).nick, "Ann")
    }

    // MARK: - When they read (libtacky 1.2.22 `read_at`)

    func testTheReadTimeComesFromTheListAndTheEvent() throws {
        let readers = try model()
        readers.set([reader("occ:a", nick: "Ann", at: 5, readAt: base + 50), reader("occ:b", nick: "Bob", at: 3)])
        XCTAssertEqual(readers.readers?.map(\.readAt), [base + 50, 0], "0 from a reader kept before 1.2.22")
        readers.handle(XMPPEvent(moved("occ:b", nick: "Bob", at: 7, readAt: base + 70)).kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.first?.readAt, base + 70)
        readers.handle(XMPPEvent(moved("occ:c", nick: "Cy", at: 6)).kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.first { $0.reader == "occ:c" }?.readAt, 0, "an event without read_at: no time")
    }

    func testAReaderWithNoTimeShowsNone() {
        XCTAssertNil(ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1).readDate)
        XCTAssertNil(ChatSeenList.readTime(of: ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1)))
    }

    func testAReadTimeTodayIsTheTimeAlone() {
        let now = Date()
        let readAt = Int64(now.timeIntervalSince1970 * 1_000_000)
        let reader = ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1, readAt: readAt)
        XCTAssertEqual(reader.readDate.map { Int64($0.timeIntervalSince1970) }, Int64(now.timeIntervalSince1970))
        XCTAssertEqual(ChatSeenList.readTime(of: reader, now: now), ChatDateFormatting.timeOfDayFormatter.string(from: now))
    }

    func testAnOlderReadTimeSaysTheDayToo() throws {
        let now = Date()
        let then = try XCTUnwrap(ChatDateFormatting.autoupdatingCalendar.date(byAdding: .day, value: -10, to: now))
        let reader = ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1, readAt: Int64(then.timeIntervalSince1970 * 1_000_000))
        let time = ChatDateFormatting.timeOfDayFormatter.string(from: then)
        XCTAssertEqual(ChatSeenList.readTime(of: reader, now: now), "\(then.chatListDateString(referenceDate: now)), \(time)")
    }

    // MARK: - A 1:1 chat: the peer is its one reader, no eye

    private let peerChat = "ann@example.org"

    func testAOneToOneChatsPeerIsItsReader() throws {
        let readers = try model(peerChat)
        readers.set([reader("jid:ann@example.org", nick: "Ann", jid: "ann@example.org", at: 2, readAt: base + 20)])
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1), row(2), row(3, remote: "delivered")]))
        marks.set(readers: readers.readers)
        let rows = configs(marks.rows)
        XCTAssertEqual(rows.map(\.readBy.count), [1, 1, 0], "every row up to their read point, as Telegram's pair")
        XCTAssertEqual(rows[0].readBy.names, ["Ann"])
        XCTAssertEqual(rows[0].readBy.readers.first?.readAt, base + 20)
    }

    func testAOneToOneMoveIsPickedForThatChat() throws {
        let event = XMPPEvent(moved("jid:ann@example.org", nick: "Ann", jid: "ann@example.org", at: 4, in: peerChat, readAt: base + 40))
        XCTAssertTrue(ChatReadersModel.wants(event, owner: try BareJID(account), chatJID: peerChat))
        XCTAssertFalse(ChatReadersModel.wants(event, owner: try BareJID(account), chatJID: "bob@example.org"))
        let readers = try model(peerChat)
        readers.set([])
        readers.handle(event.kind)
        readers.flush()
        XCTAssertEqual(readers.readers?.map(\.name), ["Ann"])
        XCTAssertEqual(readers.readers?.first?.readAt, base + 40)
    }

    func testANoteToSelfHasNoReader() throws {
        let readers = try model(account)
        readers.set([reader("jid:me@example.org", jid: account, at: 1)])
        XCTAssertEqual(readers.readers, [])
    }

    func testReadReceiptsOffCountNoPeer() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1)]))
        marks.set(readers: [ChatRoomReader(reader: "jid:ann@example.org", name: "Ann", timestamp: base + 1, realJid: "ann@example.org")])
        XCTAssertEqual(configs(marks.rows).map(\.readBy.count), [1])
        marks.set(counting: false)
        XCTAssertEqual(configs(marks.rows).map(\.readBy), [.none])
    }
}

/// Our message's readers and reactors as one list, after Telegram's seen-by list (ReactionListContextMenuContent).
@MainActor
final class ChatSeenByTests: XCTestCase {
    private let account = "me@example.org"

    private func person(_ nick: String, at stamp: Int64) -> ChatRoomReader {
        ChatRoomReader(reader: "occ:" + nick, name: nick, timestamp: stamp, nick: nick)
    }

    private func kind(_ emoji: String, _ reactors: [String]) -> ChatReactionKind {
        ChatReactionKind(emoji: emoji, count: reactors.count, mine: false, reactors: reactors)
    }

    func testInARoomAReactionStandsInItsReadersRowByTheNick() {
        let readBy = ChatReadBy(readers: [person("Ann", at: 5), person("Bob", at: 3), person("Cy", at: 1)])
        let seen = ChatSeenBy.merged(
            readBy, kinds: [kind("👍", ["Bob", "Dee", "Me"]), kind("❤️", ["Cy", "Bob"])], isRoom: true, isOurs: { $0 == "Me" }, name: { $0 }
        )
        XCTAssertEqual(seen.entries.map(\.reader.name), ["Bob", "Cy", "Dee", "Ann"], "who reacted first, newest read first, then who only read")
        XCTAssertEqual(seen.entries.map(\.reactions), [["👍", "❤️"], ["❤️"], ["👍"], []])
        XCTAssertEqual(seen.entries.map(\.didRead), [true, true, false, true])
        XCTAssertEqual(seen.count, 4, "our own reaction is no one's")
        XCTAssertEqual(seen.entries[2].reader.nick, "Dee", "one who only reacted keeps the nick, for the picture and the card")
        XCTAssertEqual(seen.faces.map(\.name), ["Bob", "Cy", "Dee"])
    }

    func testInAOneToOneChatThePeerIsMatchedByTheBareJID() {
        let peer = ChatRoomReader(reader: "jid:peer@example.org", name: "Peer", timestamp: 4, realJid: "peer@example.org", readAt: 9)
        let kinds = [kind("🔥", ["Peer@Example.org/phone", account])]
        let seen = ChatSeenBy.merged(ChatReadBy(readers: [peer]), kinds: kinds, isRoom: false, isOurs: { $0 == self.account }, name: { _ in "Peer" })
        XCTAssertEqual(seen.entries, [ChatSeenEntry(reader: peer, didRead: true, reactions: ["🔥"])])
    }

    func testOneWhoReactedWithoutAReadMarkerIsListed() {
        let seen = ChatSeenBy.merged(.none, kinds: [kind("👍", ["peer@example.org"])], isRoom: false, isOurs: { _ in false }, name: { _ in "Peer" })
        XCTAssertEqual(seen.entries.map(\.reader.name), ["Peer"])
        XCTAssertEqual(seen.entries.first?.reader.realJid, "peer@example.org")
        XCTAssertEqual(seen.entries.first?.didRead, false)
        XCTAssertNil(ChatSeenList.readTime(of: seen.entries[0].reader), "no read time for them")
        XCTAssertEqual(seen.title, ChatReadBy.title(count: 1))
    }

    func testWhoseReactionCameInTheClearIsMarkedReaderOrNot() {
        let kinds = [
            ChatReactionKind(emoji: "👍", count: 3, mine: false, reactors: ["Ann", "Bob", "Dee"], unsealed: ["Bob", "Dee"]),
            ChatReactionKind(emoji: "❤️", count: 1, mine: false, reactors: ["Ann"])
        ]
        let readBy = ChatReadBy(readers: [person("Ann", at: 3), person("Bob", at: 2), person("Cy", at: 1)])
        let seen = ChatSeenBy.merged(readBy, kinds: kinds, isRoom: true, isOurs: { _ in false }, name: { $0 })
        XCTAssertEqual(seen.entries.map(\.reader.name), ["Ann", "Bob", "Dee", "Cy"])
        XCTAssertEqual(seen.entries.map(\.isUnsealed), [false, true, true, false])
        XCTAssertEqual(ChatSeenList.spoken(seen.entries[2]), "Dee, 👍, not end-to-end encrypted")

        let peer = ChatReactionKind(emoji: "👍", count: 1, mine: false, reactors: ["Peer@example.org/a"], unsealed: ["Peer@example.org/a"])
        let one = ChatSeenBy.merged(.none, kinds: [peer], isRoom: false, isOurs: { _ in false }, name: { _ in "Peer" })
        XCTAssertEqual(one.entries.map(\.isUnsealed), [true], "by the bare jid in a 1:1 chat")
    }

    func testWithNoReactionsTheReadersKeepTheirOrder() {
        let readBy = ChatReadBy(readers: [person("Ann", at: 3), person("Bob", at: 2), person("Cy", at: 1)])
        let seen = ChatSeenBy.merged(readBy, kinds: [], isRoom: true, isOurs: { _ in false }, name: { $0 })
        XCTAssertEqual(seen.entries.map(\.reader), readBy.readers)
        XCTAssertTrue(seen.entries.allSatisfy { $0.didRead && $0.reactions.isEmpty })
        XCTAssertEqual(seen.views, ChatReadBy.views(count: readBy.count))
        XCTAssertTrue(ChatSeenBy.merged(.none, kinds: [], isRoom: true, isOurs: { _ in false }, name: { $0 }).isEmpty)
    }

    func testTabsComeWithManyReactionsOfMoreThanOneKind() {
        let few = ChatSeenBy(entries: (0 ..< 5).map { ChatSeenEntry(reader: person("P\($0)", at: 1), didRead: true, reactions: ["👍", "🔥"]) })
        XCTAssertEqual(ChatSeenList.tabs(few), [], "ten reactions: no tabs (Telegram's more than ten)")
        let one = ChatSeenBy(entries: (0 ..< 12).map { ChatSeenEntry(reader: person("P\($0)", at: 1), didRead: true, reactions: ["👍"]) })
        XCTAssertEqual(ChatSeenList.tabs(one), [], "one kind: no tabs")
        var entries = (0 ..< 8).map { ChatSeenEntry(reader: person("P\($0)", at: 1), didRead: true, reactions: ["🔥"]) }
        entries += (8 ..< 12).map { ChatSeenEntry(reader: person("P\($0)", at: 1), didRead: true, reactions: ["👍", "🔥"]) }
        entries.append(ChatSeenEntry(reader: person("Q", at: 1), didRead: true))
        let many = ChatSeenBy(entries: entries)
        XCTAssertEqual(ChatSeenList.tabs(many), [
            ChatSeenTab(emoji: nil, count: 13), ChatSeenTab(emoji: "🔥", count: 12), ChatSeenTab(emoji: "👍", count: 4)
        ])
        XCTAssertEqual(ChatSeenList.shown(many, tab: "👍").map(\.reader.name), ["P8", "P9", "P10", "P11"])
        XCTAssertEqual(ChatSeenList.shown(many, tab: nil).count, 13)
    }

    func testARowSaysTheNameTheReadTimeAndTheReactions() {
        let now = Date()
        let ann = ChatRoomReader(reader: "occ:a", name: "Ann", timestamp: 1, nick: "Ann", readAt: Int64(now.timeIntervalSince1970 * 1_000_000))
        let time = ChatDateFormatting.timeOfDayFormatter.string(from: now)
        XCTAssertEqual(ChatSeenList.spoken(ChatSeenEntry(reader: ann, didRead: true, reactions: ["👍"])), "Ann, read \(time), 👍")
        XCTAssertEqual(ChatSeenList.spoken(ChatSeenEntry(reader: person("Dee", at: 0), didRead: false, reactions: ["👍"])), "Dee, 👍")
    }
}
