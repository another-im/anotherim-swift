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
            "timestamp": .number(Double(base + step * minute)), "is_outgoing": .bool(outgoing), "id": .string("m\(base + step * minute)"),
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
        await waitUntil { await MainActor.run { !model.unreadMentions.isEmpty } }
        XCTAssertEqual(steps(model.unreadMentions), [3, 5], "read ones and our own are left out")
    }

    func testEachJumpTakesTheOldestAndLandsOnIt() async throws {
        let rows = [row(1), row(2, mentionsMe: true), row(3), row(4, mentionsMe: true)]
        let (model, _) = try await open(rows: rows, readStep: 1, unread: 3)
        await waitUntil { await MainActor.run { model.unreadMentions.count == 2 } }
        model.gotoNextMention()
        XCTAssertEqual(steps(model.unreadMentions), [4])
        XCTAssertEqual(model.scrollRequest?.id, ChatScreenItem.messageID(base + 2 * minute))
        model.gotoNextMention()
        XCTAssertTrue(model.unreadMentions.isEmpty)
        XCTAssertEqual(model.scrollRequest?.id, ChatScreenItem.messageID(base + 4 * minute))
    }

    /// A mention on screen is seen; the read point is not moved by the rows shown (reading as the list
    /// scrolls is not on this line).
    func testAMentionOnScreenIsSeenAndMarkingThemReadMovesTheReadPointToTheNewest() async throws {
        let rows = [row(1), row(2, mentionsMe: true), row(3), row(4, mentionsMe: true), row(5)]
        let (model, transport) = try await open(rows: rows, readStep: 1, unread: 4)
        await waitUntil { await MainActor.run { model.unreadMentions.count == 2 } }
        model.rowsShown([ChatScreenItem.messageID(base + 2 * minute)])
        // seen once the list has landed
        await waitUntil { await MainActor.run { model.unreadMentions.count == 1 } }
        XCTAssertEqual(steps(model.unreadMentions), [4])
        transport.clear()
        model.markMentionsRead()
        XCTAssertTrue(model.unreadMentions.isEmpty)
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }
        XCTAssertEqual(transport.last("message", "mark_own_read")?.args["id"].stringValue, "m\(base + 4 * minute)")
    }

    func testAChatTheListCountsNoMentionInIsNotSearched() async throws {
        let rows = [row(1), row(2, mentionsMe: true)]
        let (model, transport) = try await open(rows: rows, readStep: 1, unread: 1, listMentions: 0)
        await settle()
        XCTAssertTrue(transport.calls("message", "history").allSatisfy { $0.args["after"].isNull })
        XCTAssertTrue(model.unreadMentions.isEmpty)
    }

    func testReadingToTheNewestRowLeavesNoMention() async throws {
        let rows = [row(1), row(2, mentionsMe: true)]
        let (model, transport) = try await open(rows: rows, readStep: 1, unread: 1)
        await waitUntil { await MainActor.run { model.unreadMentions.count == 1 } }
        await settle()
        model.setAtBottom(true)
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }
        XCTAssertTrue(model.unreadMentions.isEmpty)
    }
}
