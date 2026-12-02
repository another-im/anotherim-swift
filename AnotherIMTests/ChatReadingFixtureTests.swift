import Foundation
import XCTest
@testable import AnotherIM

/// What an open chat asks the backend and shows, step by step, as it is now: the read point and the
/// new messages line, the pages, the jumps, a catch-up over the opening, reading. A change to how the
/// chat reads keeps these transcripts as they are, unless it means to change what they say.
@MainActor
final class ChatReadingFixtureTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    nonisolated private static let base: Int64 = 1_780_000_000_000_000
    nonisolated private static let minute: Int64 = 60_000_000

    private final class Run {
        let model: ChatViewModel
        let transport: FakeTransport
        let store: Shared<[JSONValue]>
        let hold: ChatScreenHold
        var lines: [String] = []
        var token: UInt64 = 0

        init(model: ChatViewModel, transport: FakeTransport, store: Shared<[JSONValue]>, hold: ChatScreenHold) {
            self.model = model
            self.transport = transport
            self.store = store
            self.hold = hold
        }
    }

    private var runs: [Run] = []

    override func tearDown() async throws {
        for run in runs { run.hold.disappeared() }
        runs = []
        try await super.tearDown()
    }

    // MARK: - The store

    nonisolated private static func stamp(_ minute: Int) -> Int64 {
        base + Int64(minute) * Self.minute
    }

    private static func row(_ minute: Int, outgoing: Bool = false, replyTo: Int? = nil) -> JSONValue {
        var row: [String: JSONValue] = [
            "timestamp": .number(Double(stamp(minute))), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
            "id": .string("r\(minute)"), "from_jid": outgoing ? "me@example.org" : "ann@example.org",
            "server_status": "sent", "content": ["type": "text", "body": .string("m\(minute)")]
        ]
        if let replyTo {
            row["reply_id"] = .string("r\(replyTo)")
            row["reply_to"] = "ann@example.org"
        }
        return .object(row)
    }

    private static func rows(_ minutes: ClosedRange<Int>) -> [JSONValue] {
        minutes.map { row($0) }
    }

    /// The page around a stamp, as `message goto` reads it.
    nonisolated private static func around(_ rows: [JSONValue], _ date: Int64, limit: Int) -> JSONValue {
        let older = rows.filter { $0["timestamp"].int64Value <= date }.suffix(limit / 2)
        let newer = rows.filter { $0["timestamp"].int64Value > date }.prefix(limit - older.count)
        let anchor = rows.first { $0["timestamp"].int64Value >= date }?["timestamp"].int64Value ?? 0
        return ["messages": .array(Array(older) + Array(newer)), "anchor": .number(Double(anchor))]
    }

    /// A chat with `rows` stored, read up to `read` with `unread` after it.
    private func open(
        _ rows: [JSONValue], read: Int, unread: Int, catchup: Bool = false, failing: Shared<Bool>? = nil
    ) async throws -> Run {
        let store = Shared(rows)
        let transport = FakeTransport()
        let readPoint = Self.stamp(read)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            let rows = store.value
            let limit = frame.args["limit"].intValue
            switch (frame.module, frame.method) {
            case ("message", "history"):
                if failing?.value == true {
                    failing?.value = false
                    return transport.fail(token, "the archive did not answer")
                }
                if let before = frame.args["before"].int64 {
                    return transport.answer(token, .array(Array(rows.filter { $0["timestamp"].int64Value < before }.suffix(limit))))
                }
                if let after = frame.args["after"].int64 {
                    return transport.answer(token, .array(Array(rows.filter { $0["timestamp"].int64Value > after }.prefix(limit))))
                }
                transport.answer(token, .array(Array(rows.suffix(limit))))

            case ("message", "goto"):
                transport.answer(token, Self.around(rows, frame.args["date"].int64Value, limit: limit))

            case ("message", "goto_reply"):
                let id = frame.args["reply_id"].stringValue
                let date = rows.first { $0["id"].stringValue == id }?["timestamp"].int64Value ?? .max
                transport.answer(token, Self.around(rows, date, limit: limit))

            case ("message", "own_read"):
                transport.answer(token, ["timestamp": .number(Double(readPoint)), "unread": .number(Double(unread))])

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                transport.answer(token, .array([]))

            default:
                transport.answer(token, .null)
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        try await runtime.start()
        if catchup {
            let owner = owner
            transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
            await waitUntil { await runtime.isCatchingUp(owner, chat: "ann@example.org") }
        }
        let entry = ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]))
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry)
        let run = Run(model: model, transport: transport, store: store, hold: ChatScreenHold(chat: model))
        runs.append(run)
        await step(run, "open") { run.hold.appeared() }
        return run
    }

    // MARK: - The transcript

    private func step(_ run: Run, _ name: String, _ action: () async -> Void) async {
        run.transport.clear()
        await action()
        await settle(run)
        run.lines.append("> \(name)")
        run.lines += run.transport.sent.compactMap(Self.line).sorted()
        run.lines.append("= " + Self.kinds(run.model.items).joined(separator: " "))
        if let request = run.model.scrollRequest, request.token != run.token {
            run.token = request.token
            run.lines.append("= scroll \(Self.item(request.id)) \(request.position)")
        }
        let model = run.model
        run.lines.append(
            "= tail \(model.atTail) exhausted \(model.olderExhausted) error \(model.historyError != nil) mentions \(model.unreadMentions.count)"
        )
    }

    /// Quiet: nothing sent, drawn or asked to scroll for longer than the landing's settle.
    private func settle(_ run: Run) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        let quiet = ChatViewModel.landingSettle + .milliseconds(250)
        var seen = snapshot(run)
        var since = clock.now
        while clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
            let now = snapshot(run)
            if now != seen {
                seen = now
                since = clock.now
            } else if clock.now - since >= quiet {
                return
            }
        }
    }

    private func snapshot(_ run: Run) -> String {
        "\(run.transport.sent.count) \(Self.kinds(run.model.items)) \(run.model.scrollRequest?.token ?? 0)"
    }

    /// What reads or moves the chat; the frames every open sends alike are left out.
    private static func line(_ frame: FakeTransport.SentFrame) -> String? {
        let args = frame.args
        let tag = args["tag"].stringValue.split(separator: "/").last.map(String.init) ?? ""
        switch (frame.module, frame.method) {
        case ("message", "history"):
            var words = ["history", tag]
            if let before = args["before"].int64 { words.append("before=\(name(before))") }
            if let after = args["after"].int64 { words.append("after=\(name(after))") }
            words.append("limit=\(args["limit"].intValue)")
            return words.joined(separator: " ")

        case ("message", "goto"):
            return "goto \(name(args["date"].int64Value))"

        case ("message", "goto_reply"):
            return "goto_reply \(args["reply_id"].stringValue)"

        case ("message", "cancel"):
            return "cancel \(tag)"

        case ("message", "own_read"):
            return "own_read"

        case ("message", "mark_own_read"), ("message", "mark_displayed"):
            return "\(frame.method) \(args["id"].stringValue)"

        case ("message", "pull"):
            return "pull \(args["event"].stringValue)"

        default:
            return nil
        }
    }

    private static func name(_ value: Int64) -> String {
        let offset = value - base
        let whole = (offset + minute / 2) / minute
        let rest = offset - whole * minute
        if rest == 0 { return "m\(whole)" }
        return rest < 0 ? "m\(whole)-\(-rest)" : "m\(whole)+\(rest)"
    }

    private static func item(_ id: ChatScreenItem.ID) -> String {
        if id == ChatScreenItem.newMessagesID { return "new" }
        for minute in -1 ... 400 where id == ChatScreenItem.messageID(stamp(minute)) {
            return "m\(minute)"
        }
        return "\(id)"
    }

    private static func kinds(_ items: [ChatScreenItem]) -> [String] {
        let names = items.compactMap { item -> String? in
            switch item {
            case .message(let container): name(container.message.timestamp)
            case .unreadableRun: "run"
            case .notice: "notice"
            case .daySeparator: nil
            case .newMessages: "new"
            }
        }
        return compress(names)
    }

    /// `m1..m50` for a run of consecutive rows.
    private static func compress(_ names: [String]) -> [String] {
        var out: [String] = []
        var start: Int?
        var last: Int?
        func flush() {
            guard let first = start, let end = last else { return }
            out.append(first == end ? "m\(first)" : "m\(first)..m\(end)")
            start = nil
            last = nil
        }
        for name in names {
            if name.hasPrefix("m"), let value = Int(name.dropFirst()) {
                if let end = last, value == end + 1 {
                    last = value
                } else {
                    flush()
                    start = value
                    last = value
                }
            } else {
                flush()
                out.append(name)
            }
        }
        flush()
        return out
    }

    private func check(_ run: Run, _ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        if let dump = ProcessInfo.processInfo.environment["READING_DUMP"] {
            let url = URL(fileURLWithPath: dump).appendingPathComponent("\(name).txt")
            try? run.lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(run.lines, expected, file: file, line: line)
    }

    private func emit(_ run: Run, _ name: String, _ args: TackyArgs) {
        run.transport.emit("message", name, args)
    }
}

extension ChatReadingFixtureTests {
    // MARK: - Opening

    func testAChatWithNothingUnread() async throws {
        let run = try await open(Self.rows(1 ... 3), read: 3, unread: 0)
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "own_read",
            "pull Tail",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0"
        ])
    }

    func testAChatWithUnreadRows() async throws {
        let run = try await open(Self.rows(1 ... 3), read: 1, unread: 2)
        check(run, [
            "> open",
            "history init limit=50",
            "mark_displayed r3",
            "mark_own_read r3",
            "own_read",
            "own_read",
            "pull Tail",
            "= m1 new m2..m3",
            "= scroll new top",
            "= tail true exhausted false error false mentions 0"
        ])
    }

    func testAReadPointPastTheNewestPage() async throws {
        let run = try await open(Self.rows(1 ... 120), read: 10, unread: 110)
        check(run, [
            "> open",
            "goto m10",
            "history init limit=50",
            "own_read",
            "pull Tail",
            "= m1..m10 new m11..m50",
            "= scroll new top",
            "= tail false exhausted false error false mentions 0"
        ])
    }

    func testOlderPagesToTheStart() async throws {
        let run = try await open(Self.rows(1 ... 120), read: 120, unread: 0)
        await step(run, "older") { run.model.loadOlder() }
        await step(run, "older again") { run.model.loadOlder() }
        await step(run, "older at the start") { run.model.loadOlder() }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "own_read",
            "pull Tail",
            "= m71..m120",
            "= tail true exhausted false error false mentions 0",
            "> older",
            "history old before=m71 limit=50",
            "= m21..m120",
            "= tail true exhausted false error false mentions 0",
            "> older again",
            "history old before=m21 limit=50",
            "= m1..m120",
            "= tail true exhausted false error false mentions 0",
            "> older at the start",
            "history old before=m1 limit=50",
            "= m1..m120",
            "= tail true exhausted true error false mentions 0"
        ])
    }

    func testAFailedPageAndRetry() async throws {
        let failing = Shared(true)
        let run = try await open(Self.rows(1 ... 3), read: 3, unread: 0, failing: failing)
        await step(run, "retry") { run.model.retry() }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "pull Tail",
            "= ",
            "= tail true exhausted false error true mentions 0",
            "> retry",
            "history init limit=50",
            "own_read",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0"
        ])
    }
}

extension ChatReadingFixtureTests {
    // MARK: - Jumps

    func testAReplyJumpInsideTheWindow() async throws {
        let rows = Self.rows(1 ... 3) + [Self.row(4, replyTo: 2)]
        let run = try await open(rows, read: 4, unread: 0)
        let reply = try XCTUnwrap(run.model.messages.last)
        await step(run, "reply") { run.model.gotoReply(reply) }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "own_read",
            "pull Tail",
            "= m1..m4",
            "= tail true exhausted false error false mentions 0",
            "> reply",
            "goto_reply r2",
            "= m1..m4",
            "= scroll m2 center",
            "= tail true exhausted false error false mentions 0"
        ])
    }

    func testAReplyJumpOutOfTheWindowAndBackDown() async throws {
        let rows = Self.rows(1 ... 119) + [Self.row(120, replyTo: 5)]
        let run = try await open(rows, read: 110, unread: 10)
        let reply = try XCTUnwrap(run.model.messages.last)
        await step(run, "reply") { run.model.gotoReply(reply) }
        await step(run, "off the bottom") { run.model.setAtBottom(false) }
        await step(run, "down") { run.model.resetToBottom() }
        check(run, [
            "> open",
            "history init limit=50",
            "mark_displayed r120",
            "mark_own_read r120",
            "own_read",
            "own_read",
            "pull Tail",
            "= m71..m110 new m111..m120",
            "= scroll new top",
            "= tail true exhausted false error false mentions 0",
            "> reply",
            "goto_reply r5",
            "= m1..m50",
            "= scroll m5 center",
            "= tail false exhausted false error false mentions 0",
            "> off the bottom",
            "= m1..m50",
            "= tail false exhausted false error false mentions 0",
            "> down",
            "history init limit=50",
            "= m71..m110 new m111..m120",
            "= tail true exhausted false error false mentions 0"
        ])
    }

    func testASearchHitBeforeTheReadPointIsKnown() async throws {
        let run = try await open(Self.rows(1 ... 120), read: 100, unread: 20)
        await step(run, "search hit") { run.model.goto(timestamp: Self.stamp(30)) }
        check(run, [
            "> open",
            "history init limit=50",
            "mark_displayed r120",
            "mark_own_read r120",
            "own_read",
            "own_read",
            "pull Tail",
            "= m71..m100 new m101..m120",
            "= scroll new top",
            "= tail true exhausted false error false mentions 0",
            "> search hit",
            "goto m30",
            "= m6..m55",
            "= scroll m30 center",
            "= tail false exhausted false error false mentions 0"
        ])
    }
}

extension ChatReadingFixtureTests {
    // MARK: - Catch-up

    func testOpenedUnderACatchupThatFillsTheHole() async throws {
        let run = try await open(Self.rows(1 ... 2) + Self.rows(13 ... 15), read: 2, unread: 13, catchup: true)
        await step(run, "the chat's walk ends") {
            run.store.value = Self.rows(1 ... 15)
            emit(run, "CatchupDone", ["acc": "me@example.org", "jid": "ann@example.org", "count": 10])
        }
        await step(run, "the account's catch-up ends") {
            emit(run, "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 10])
        }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "pull Tail",
            "= m1..m2 new m13..m15",
            "= scroll new top",
            "= tail true exhausted false error false mentions 0",
            "> the chat's walk ends",
            "history catchup after=m15 limit=50",
            "history fresh after=m1-1 limit=55",
            "mark_displayed r15",
            "mark_own_read r15",
            "own_read",
            "= m1..m2 new m3..m15",
            "= scroll new top",
            "= tail true exhausted false error false mentions 0",
            "> the account's catch-up ends",
            "history catchup after=m15 limit=50",
            "= m1..m2 new m3..m15",
            "= tail true exhausted false error false mentions 0"
        ])
    }

    func testAReplyJumpDuringACatchup() async throws {
        let rows = Self.rows(1 ... 119) + [Self.row(120, replyTo: 5)]
        let run = try await open(rows, read: 120, unread: 0)
        await step(run, "catch-up starts") { emit(run, "CatchupStarted", ["acc": "me@example.org", "jid": ""]) }
        let reply = try XCTUnwrap(run.model.messages.last)
        await step(run, "reply") { run.model.gotoReply(reply) }
        await step(run, "catch-up ends") { emit(run, "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 0]) }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "own_read",
            "pull Tail",
            "= m71..m120",
            "= tail true exhausted false error false mentions 0",
            "> catch-up starts",
            "= m71..m120",
            "= tail true exhausted false error false mentions 0",
            "> reply",
            "goto_reply r5",
            "= m1..m50",
            "= scroll m5 center",
            "= tail false exhausted false error false mentions 0",
            "> catch-up ends",
            "history fresh after=m1-1 limit=100",
            "= m1..m100",
            "= tail false exhausted false error false mentions 0"
        ])
    }

    func testACatchupShortOfTheTailWithTheReaderAtTheBottom() async throws {
        let run = try await open(Self.rows(1 ... 3), read: 3, unread: 0)
        await step(run, "catch-up starts") { emit(run, "CatchupStarted", ["acc": "me@example.org", "jid": ""]) }
        await step(run, "catch-up ends past a page") {
            run.store.value = Self.rows(1 ... 70)
            emit(run, "Tail", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(Self.stamp(70)))])
            emit(run, "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 67])
        }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "own_read",
            "pull Tail",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0",
            "> catch-up starts",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0",
            "> catch-up ends past a page",
            "history catchup after=m3 limit=50",
            "history init limit=50",
            "mark_displayed r70",
            "mark_own_read r70",
            "= m21..m70",
            "= tail true exhausted false error false mentions 0"
        ])
    }

    func testACatchupShortOfTheTailWithTheReaderUp() async throws {
        let run = try await open(Self.rows(1 ... 3), read: 3, unread: 0)
        await step(run, "off the bottom") { run.model.setAtBottom(false) }
        await step(run, "catch-up starts") { emit(run, "CatchupStarted", ["acc": "me@example.org", "jid": ""]) }
        await step(run, "catch-up ends past a page") {
            run.store.value = Self.rows(1 ... 70)
            emit(run, "Tail", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(Self.stamp(70)))])
            emit(run, "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 67])
        }
        await step(run, "back to the bottom") { run.model.setAtBottom(true) }
        check(run, [
            "> open",
            "history init limit=50",
            "own_read",
            "own_read",
            "pull Tail",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0",
            "> off the bottom",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0",
            "> catch-up starts",
            "= m1..m3",
            "= tail true exhausted false error false mentions 0",
            "> catch-up ends past a page",
            "history catchup after=m3 limit=50",
            "= m1..m53",
            "= tail false exhausted false error false mentions 0",
            "> back to the bottom",
            "history new after=m53 limit=50",
            "mark_displayed r70",
            "mark_own_read r70",
            "= m1..m70",
            "= tail true exhausted false error false mentions 0"
        ])
    }
}

extension ChatReadingFixtureTests {
    // MARK: - Live rows and reading

    func testLiveRowsReadOnlyWhileTheChatIsReadAndOurAnswerTakesTheLine() async throws {
        let run = try await open(Self.rows(1 ... 3), read: 1, unread: 2)
        await step(run, "a row at the bottom") {
            run.store.value.append(Self.row(4))
            emit(run, "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": Self.row(4)])
        }
        await step(run, "off the bottom") { run.model.setAtBottom(false) }
        await step(run, "a row while up") {
            run.store.value.append(Self.row(5))
            emit(run, "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": Self.row(5)])
        }
        await step(run, "covered") { run.hold.disappeared() }
        await step(run, "back to the bottom while covered") { run.model.setAtBottom(true) }
        await step(run, "shown") { run.hold.appeared() }
        await step(run, "our answer") {
            run.store.value.append(Self.row(6, outgoing: true))
            emit(run, "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": Self.row(6, outgoing: true)])
        }
        check(run, [
            "> open",
            "history init limit=50",
            "mark_displayed r3",
            "mark_own_read r3",
            "own_read",
            "own_read",
            "pull Tail",
            "= m1 new m2..m3",
            "= scroll new top",
            "= tail true exhausted false error false mentions 0",
            "> a row at the bottom",
            "mark_displayed r4",
            "mark_own_read r4",
            "= m1 new m2..m4",
            "= tail true exhausted false error false mentions 0",
            "> off the bottom",
            "= m1 new m2..m4",
            "= tail true exhausted false error false mentions 0",
            "> a row while up",
            "= m1 new m2..m5",
            "= tail true exhausted false error false mentions 0",
            "> covered",
            "= m1 new m2..m5",
            "= tail true exhausted false error false mentions 0",
            "> back to the bottom while covered",
            "= m1 new m2..m5",
            "= tail true exhausted false error false mentions 0",
            "> shown",
            "mark_displayed r5",
            "mark_own_read r5",
            "= m1 new m2..m5",
            "= tail true exhausted false error false mentions 0",
            "> our answer",
            "mark_displayed r6",
            "mark_own_read r6",
            "= m1..m6",
            "= tail true exhausted false error false mentions 0"
        ])
    }
}

/// A value the store closure reads while the test changes it.
private final class Shared<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
