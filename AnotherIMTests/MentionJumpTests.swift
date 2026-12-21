import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class MentionJumpTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let roomJID = try! BareJID("team@conference.example.org") // swiftlint:disable:this force_try
    private let base: Int64 = 1_780_000_000_000_000
    private let minute: Int64 = 60_000_000
    private var hold: ChatScreenHold?

    override func tearDown() async throws {
        hold?.disappeared()
        hold = nil
    }

    private func row(_ step: Int64, mentionsMe: Bool = false, outgoing: Bool = false) -> JSONValue {
        [
            "timestamp": .number(Double(base + step * minute)), "id": .string("r\(step)"), "is_outgoing": .bool(outgoing),
            "jid": "team@conference.example.org?join",
            "from_jid": outgoing ? "team@conference.example.org/me" : "team@conference.example.org/ann",
            "mentions_me": .bool(mentionsMe), "server_status": "sent", "content": ["type": "text", "body": "hi"]
        ]
    }

    private func open(rows: [JSONValue], readStep: Int64, unread: Int, listMentions: Int? = nil) async throws -> (ChatViewModel, FakeTransport) {
        let readPoint = base + readStep * minute
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                let limit = frame.args["limit"].intValue
                if let after = frame.args["after"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value > after }.prefix(limit)))
                }
                return .array(Array(rows.suffix(limit)))

            case ("message", "own_read"):
                return ["timestamp": .number(Double(readPoint)), "unread": .number(Double(unread))]

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        let entry = listMentions.map {
            ChatEntry(.object(["jid": "team@conference.example.org?join", "groupchat": true, "unread_mentions": .number(Double($0))]))
        }
        let model = ChatViewModel(appEnv: env, owner: owner, peer: roomJID, entry: entry, isRoom: true)
        // scrolled up, or the whole window is read at once
        model.setAtBottom(false)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        await waitUntil { await MainActor.run { model.messages.count == rows.count } }
        return (model, transport)
    }

    private func steps(_ timestamps: [Int64]) -> [Int64] {
        timestamps.map { ($0 - base) / minute }
    }

    func testTheMentionsPastTheReadPointAreFoundOldestFirst() async throws {
        let rows = [row(1, mentionsMe: true), row(2), row(3, mentionsMe: true), row(4, mentionsMe: true, outgoing: true), row(5, mentionsMe: true)]
        let (model, _) = try await open(rows: rows, readStep: 2, unread: 3)
        await waitUntil { await MainActor.run { !model.mentions.isEmpty } }
        XCTAssertEqual(steps(model.mentions.unread), [3, 5], "read ones and our own are left out")
    }

    func testEachJumpTakesTheOldestAndLandsOnIt() async throws {
        let rows = [row(1), row(2, mentionsMe: true), row(3), row(4, mentionsMe: true)]
        let (model, _) = try await open(rows: rows, readStep: 1, unread: 3)
        await waitUntil { await MainActor.run { model.mentions.count == 2 } }
        model.gotoNextMention()
        XCTAssertEqual(steps(model.mentions.unread), [4])
        XCTAssertEqual(model.scrollRequest?.id, ChatScreenItem.messageID(base + 2 * minute))
        model.gotoNextMention()
        XCTAssertTrue(model.mentions.isEmpty)
        XCTAssertEqual(model.scrollRequest?.id, ChatScreenItem.messageID(base + 4 * minute))
    }

    func testAChatTheListCountsNoMentionInIsNotSearched() async throws {
        let rows = [row(1), row(2, mentionsMe: true)]
        let (model, transport) = try await open(rows: rows, readStep: 1, unread: 1, listMentions: 0)
        await settle()
        XCTAssertTrue(transport.calls("message", "history").allSatisfy { $0.args["after"].isNull })
        XCTAssertTrue(model.mentions.isEmpty)
    }

    func testReadingToTheNewestRowLeavesNoMention() async throws {
        let rows = [row(1), row(2, mentionsMe: true)]
        let (model, transport) = try await open(rows: rows, readStep: 1, unread: 1)
        await waitUntil { await MainActor.run { model.mentions.count == 1 } }
        await settle()
        model.setAtBottom(true)
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }
        XCTAssertTrue(model.mentions.isEmpty)
    }

    // MARK: - ChatMentions alone

    func testAddKeepsOnlyNewRowsPastTheReadPointOldestFirst() {
        var mentions = ChatMentions()
        XCTAssertTrue(mentions.add([30, 10, 20, 5].map { ChatMentions.Row(timestamp: $0, id: "r\($0)") }, after: 9))
        XCTAssertEqual(mentions.unread, [10, 20, 30])
        XCTAssertFalse(mentions.add([10, 20].map { ChatMentions.Row(timestamp: $0, id: "") }, after: 0), "already there")
        XCTAssertEqual(mentions.next(), 10)
        XCTAssertFalse(mentions.add([ChatMentions.Row(timestamp: 10, id: "")], after: 0), "a mention jumped to is not counted again")
        XCTAssertEqual(mentions.readAll(), ChatMentions.Row(timestamp: 30, id: "r30"))
        XCTAssertTrue(mentions.add([ChatMentions.Row(timestamp: 40, id: "r40")], after: 0))
        mentions.read(upTo: 20)
        XCTAssertEqual(mentions.unread, [40])
        mentions.remove(40)
        XCTAssertTrue(mentions.isEmpty)
        XCTAssertNil(mentions.next())
    }

    func testAMentionFromSomeoneHiddenIsSkippedUntilTheyAreShownAgain() {
        var mentions = ChatMentions()
        var theirs = ChatMentions.Row(timestamp: 10, id: "a")
        theirs.occupantID = "A"
        theirs.nick = "ann"
        mentions.add([theirs, ChatMentions.Row(timestamp: 20, id: "b")], after: 0)
        let room = "team@conference.example.org"
        let mark = ChatHidingMark(room: room, keys: ["hide/\(room)/occ:A"], shown: [], realJIDs: RoomRealJIDs())
        mentions.skip(mark.hides)
        XCTAssertEqual(mentions.unread, [20])
        XCTAssertFalse(mentions.add([theirs], after: 0), "held apart, not new")
        mentions.skip { _ in false }
        XCTAssertEqual(mentions.unread, [10, 20])
        mentions.skip(mark.hides)
        XCTAssertEqual(mentions.next(), 20)
        XCTAssertNil(mentions.next())
    }

    func testSeekStopsAtTheCountTheListGives() async {
        let pages = SeekPages(rows: (1 ... 1000).map { Int64($0) })
        let found = await ChatMentions.seek(after: 0, wanted: 2) { after, limit in await pages.read(after: after, limit: limit) }
        XCTAssertEqual(found.prefix(2).map(\.timestamp), [7, 14])
        let reads = await pages.reads
        XCTAssertEqual(reads, 1)
    }

    func testSeekPagesUntilTheEndWithoutACount() async {
        let pages = SeekPages(rows: (1 ... 450).map { Int64($0) })
        let found = await ChatMentions.seek(after: 0, wanted: nil) { after, limit in await pages.read(after: after, limit: limit) }
        XCTAssertEqual(found.count, 450 / 7)
        let reads = await pages.reads
        XCTAssertEqual(reads, 3)
    }
}

/// A store whose every seventh row names us.
private actor SeekPages {
    let rows: [Int64]
    private(set) var reads = 0

    init(rows: [Int64]) { self.rows = rows }

    func read(after: Int64, limit: Int) -> [TackyMessage] {
        reads += 1
        return rows.filter { $0 > after }.prefix(limit).map { stamp in
            TackyMessage(.object([
                "timestamp": .number(Double(stamp)), "jid": "team@conference.example.org?join",
                "from_jid": "team@conference.example.org/ann", "mentions_me": .bool(stamp % 7 == 0),
                "content": ["type": "text", "body": "hi"]
            ]))
        }
    }
}
