import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class NewMessagesLineTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let base: Int64 = 1_780_000_000_000_000
    private let minute: Int64 = 60_000_000
    private var hold: ChatScreenHold?

    override func tearDown() async throws {
        hold?.disappeared()
        hold = nil
    }

    private func row(_ timestamp: Int64, outgoing: Bool = false, type: String = "text") -> JSONValue {
        [
            "timestamp": .number(Double(timestamp)), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
            "from_jid": outgoing ? "me@example.org" : "ann@example.org",
            "server_status": "sent", "content": ["type": .string(type), "body": "hi"]
        ]
    }

    private func kinds(_ items: [ChatScreenItem]) -> [String] {
        items.map { item in
            switch item {
            case .message(let container): "m\((container.message.timestamp - base) / minute)"
            case .unreadableRun: "run"
            case .notice: "notice"
            case .daySeparator: "day"
            case .newMessages: "new"
            }
        }
    }

    private func open(rows: [JSONValue], readPoint: JSONValue) async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                return .array(Array(rows.suffix(frame.args["limit"].intValue)))

            case ("message", "own_read"):
                return readPoint

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        let entry = ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]))
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        await waitUntil { await MainActor.run { model.messages.count == rows.count } }
        return (model, transport)
    }

    // MARK: The rows

    func testTheLineStandsOverTheFirstUnreadAndEndsTheRunBeforeIt() {
        let messages = [1, 2, 3].map { TackyMessage(row(base + $0 * minute)) }
        let items = ChatScreenLayout.buildItems(messages, firstUnread: base + 2 * minute)
        XCTAssertEqual(kinds(items), ["day", "m1", "new", "m2", "m3"])
        guard case .message(let read) = items[1], case .message(let unread) = items[3] else { return XCTFail("rows") }
        XCTAssertTrue(read.config.showsAvatar, "the run ends at the line")
        XCTAssertFalse(unread.config.showsAvatar)
    }

    func testOurOwnRowsAndCallsAreNotTheFirstUnread() {
        let messages = [
            TackyMessage(row(base + minute)),
            TackyMessage(row(base + 2 * minute, outgoing: true)),
            TackyMessage(row(base + 3 * minute, type: "call")),
            TackyMessage(row(base + 4 * minute))
        ]
        XCTAssertEqual(ChatScreenLayout.firstUnread(in: messages, after: base + minute), base + 4 * minute)
        XCTAssertNil(ChatScreenLayout.firstUnread(in: messages, after: base + 4 * minute))
    }

    // MARK: The open chat

    func testAChatOpenedWithUnreadRowsLandsOnTheLineBeforeItIsRead() async throws {
        let rows = [1, 2, 3].map { row(base + $0 * minute) }
        let (model, transport) = try await open(
            rows: rows, readPoint: ["timestamp": .number(Double(base + minute)), "unread": 2]
        )
        await waitUntil { await MainActor.run { model.scrollRequest?.id == ChatScreenItem.newMessagesID } }
        XCTAssertEqual(kinds(model.items), ["day", "m1", "new", "m2", "m3"])
        XCTAssertEqual(model.scrollRequest?.position, .top)
        XCTAssertTrue(transport.calls("message", "mark_own_read").isEmpty, "not read before the list landed")
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }
        XCTAssertEqual(kinds(model.items), ["day", "m1", "new", "m2", "m3"], "the line stays for the visit")
    }

    func testAChatWithNothingUnreadHasNoLine() async throws {
        let (model, transport) = try await open(
            rows: [row(base + minute)], readPoint: ["timestamp": .number(Double(base + minute)), "unread": 0]
        )
        await waitUntil { await MainActor.run { !transport.calls("message", "own_read").isEmpty } }
        XCTAssertEqual(kinds(model.items), ["day", "m1"])
        XCTAssertNil(model.scrollRequest)
    }

    func testOurAnswerTakesTheLineAway() async throws {
        let rows = [1, 2].map { row(base + $0 * minute) }
        let (model, transport) = try await open(
            rows: rows, readPoint: ["timestamp": .number(Double(base + minute)), "unread": 1]
        )
        await waitUntil { await MainActor.run { model.items.contains(.newMessages) } }
        transport.emit("message", "New", [
            "acc": "me@example.org", "jid": "ann@example.org", "message": row(base + 3 * minute, outgoing: true)
        ])
        await waitUntil { await MainActor.run { model.messages.count == 3 } }
        XCTAssertFalse(model.items.contains(.newMessages))
    }
}
