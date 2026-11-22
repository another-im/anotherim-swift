import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class ChatTailTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private nonisolated static let base: Int64 = 1_780_000_000_000_000
    private nonisolated static let minute: Int64 = 60_000_000
    private var hold: ChatScreenHold?

    override func tearDown() async throws {
        hold?.disappeared()
        hold = nil
    }

    private nonisolated static func stamp(_ step: Int64) -> Int64 {
        base + step * minute
    }

    private nonisolated static func row(_ step: Int64) -> JSONValue {
        [
            "timestamp": .number(Double(stamp(step))), "id": .string("r\(step)"), "is_outgoing": false,
            "jid": "ann@example.org", "from_jid": "ann@example.org",
            "server_status": "sent", "content": ["type": "text", "body": "hi"]
        ]
    }

    // 120 rows read up to the tenth: the chat opens on the line, off the tail
    private func openOnTheLine(store: TailStore) async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            let rows = store.rows
            switch (frame.module, frame.method) {
            case ("message", "history"):
                let limit = frame.args["limit"].intValue
                if let before = frame.args["before"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value < before }.suffix(limit)))
                }
                if let after = frame.args["after"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value > after }.prefix(limit)))
                }
                return .array(Array(rows.suffix(limit)))

            case ("message", "goto"):
                let date = frame.args["date"].int64Value
                let older = rows.filter { $0["timestamp"].int64Value <= date }.suffix(25)
                let newer = rows.filter { $0["timestamp"].int64Value > date }.prefix(25)
                return ["anchor": .number(Double(date)), "messages": .array(Array(older) + Array(newer))]

            case ("message", "own_read"):
                return ["timestamp": .number(Double(Self.stamp(10))), "unread": 110]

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
        await waitUntil { await MainActor.run { model.messages.first?.timestamp == Self.stamp(1) } }
        XCTAssertFalse(model.atTail)
        return (model, transport)
    }

    private func readToTheEnd(_ model: ChatViewModel) async {
        for _ in 0 ..< 6 {
            model.setAtBottom(false)
            model.setAtBottom(true)
            await settle()
        }
    }

    private func arrive(_ step: Int64, store: TailStore, transport: FakeTransport) {
        store.rows.append(Self.row(step))
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": Self.row(step)])
        transport.emit("message", "Tail", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(Self.stamp(step)))])
    }

    func testTheChatAsksForItsTailWhenItOpens() async throws {
        let (_, transport) = try await openOnTheLine(store: TailStore((1 ... 120).map { Self.row($0) }))
        let pulls = transport.calls("message", "pull")
        XCTAssertEqual(pulls.first?.args["event"].stringValue, "Tail")
        XCTAssertEqual(pulls.first?.args["jid"].stringValue, "ann@example.org")
    }

    func testReadingDownFromTheLineReachesTheTailAndGoesLive() async throws {
        let store = TailStore((1 ... 120).map { Self.row($0) })
        let (model, transport) = try await openOnTheLine(store: store)
        await readToTheEnd(model)
        XCTAssertEqual(model.messages.last?.timestamp, Self.stamp(120))
        XCTAssertTrue(model.atTail, "a page short of a full one is the store's end")

        arrive(121, store: store, transport: transport)
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == Self.stamp(121) } }
    }

    func testAReaderAtTheEndOfAWindowOffTheTailGetsWhatCame() async throws {
        let store = TailStore((1 ... 120).map { Self.row($0) })
        let (model, transport) = try await openOnTheLine(store: store)
        model.setAtBottom(true)
        await settle()
        let shown = model.messages.count
        XCTAssertFalse(model.atTail)

        // the tail moves on while the reader sits at the window's end: the page after it comes
        arrive(121, store: store, transport: transport)
        await waitUntil { await MainActor.run { model.messages.count > shown } }
    }
}

private final class TailStore: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [JSONValue]
    init(_ rows: [JSONValue]) { stored = rows }
    var rows: [JSONValue] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
