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
            "timestamp": .number(Double(timestamp)), "id": .string("r\(timestamp)"), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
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

    // MARK: Opened while a catch-up runs

    /// A chat opened while the account's catch-up walks the archive: the
    /// store holds what was read, the run's newest page, and a hole between
    /// that the walk fills later; libtacky draws the newest page over it.
    private func openUnderCatchup(
        store: Locked<[JSONValue]>, readPoint: Int64, unread: Int, running: Bool = true
    ) async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        try await runtime.start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                let rows = store.value
                let limit = frame.args["limit"].intValue
                if let before = frame.args["before"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value < before }.suffix(limit)))
                }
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
        // The run started before the chat was opened: the screen never hears its start.
        let owner = owner
        if running {
            transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
            await waitUntil { await runtime.isCatchingUp(owner, chat: "ann@example.org") }
        }
        let entry = ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]))
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        return (model, transport)
    }

    func testAChatOpenedUnderACatchupIsReadAgainAndTheLineGoesOverTheRowsItFilled() async throws {
        // m1 and m2 read, m3...m12 in the hole, m13...m15 the run's newest page.
        let store = Locked(([1, 2] + [13, 14, 15]).map { row(base + Int64($0) * minute) })
        let (model, transport) = try await openUnderCatchup(store: store, readPoint: base + 2 * minute, unread: 13)
        await waitUntil { await MainActor.run { model.items.contains(.newMessages) } }
        XCTAssertEqual(kinds(model.items), ["day", "m1", "m2", "new", "m13", "m14", "m15"])
        let landing = try XCTUnwrap(model.scrollRequest)
        XCTAssertEqual(landing.id, ChatScreenItem.newMessagesID)

        // Past the landing's settle: the rows the hole hides are not read.
        try await Task.sleep(for: ChatViewModel.landingSettle * 2)
        XCTAssertTrue(transport.calls("message", "mark_own_read").isEmpty, "nothing read while the run may fill the hole")

        // The walk fills the hole and ends: the window is read again, the
        // line goes over the first row it brought, and the list lands there.
        store.value = (1 ... 15).map { row(base + Int64($0) * minute) }
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "ann@example.org", "count": 10])
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 10])
        await waitUntil { await MainActor.run { model.messages.count == 15 } }
        await waitUntil { await MainActor.run { (model.scrollRequest?.token ?? 0) > landing.token } }
        XCTAssertEqual(kinds(model.items), ["day", "m1", "m2", "new"] + (3 ... 15).map { "m\($0)" })
        XCTAssertEqual(model.scrollRequest?.id, ChatScreenItem.newMessagesID)
        XCTAssertEqual(model.scrollRequest?.position, .top)

        // Reading counts from here: the rows fit, the list is at its newest row.
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }
    }

    func testTheRowsARefillBringsToTheTailAreRead() async throws {
        let stamps = (0 ... 6).map { base + Int64($0) * minute }
        let store = Locked([1, 2, 3].map { row(stamps[$0]) })
        let (model, transport) = try await openUnderCatchup(store: store, readPoint: stamps[2], unread: 1, running: false)
        let marked: @Sendable (Int64) -> Bool = { timestamp in
            transport.calls("message", "mark_own_read").contains { $0.args["id"].stringValue == "r\(timestamp)" }
        }
        await waitUntil { marked(stamps[3]) }

        // A catch-up starts with the chat open and read; a row lands live under it.
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        store.value.append(row(stamps[4]))
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": row(stamps[4])])
        await waitUntil { marked(stamps[4]) }

        // The newest page asked again under the run: drawn under it, read again when it is over.
        model.resetToBottom()
        await waitUntil {
            let initials = transport.calls("message", "history").filter { $0.args["tag"].stringValue.hasSuffix("/init") }
            return await MainActor.run { initials.count == 2 && model.messages.count == 4 }
        }

        // The walk brings two rows with no New and ends; the tail is known,
        // so no reconcile page follows: the refill alone reads them.
        store.value += [5, 6].map { row(stamps[$0]) }
        transport.emit("message", "Tail", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(stamps[6]))])
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 2])
        await waitUntil { await MainActor.run { model.messages.count == 6 } }
        await waitUntil { marked(stamps[6]) }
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

/// A value the store closure reads while the test changes it.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
