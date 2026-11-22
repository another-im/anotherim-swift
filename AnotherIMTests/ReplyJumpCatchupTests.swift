import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class ReplyJumpCatchupTests: XCTestCase {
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

    func testAReplyJumpDrawnUnderACatchupIsReadAgainWhenItEnds() async throws {
        // 1...5 and 11...120 stored, 6...10 in a hole the run fills later
        let store = ReplyStore((Array(1 ... 5) + Array(11 ... 120)).map { Self.row($0) })
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            let rows = store.rows
            switch (frame.module, frame.method) {
            case ("message", "history"):
                let limit = frame.args["limit"].intValue
                if let after = frame.args["after"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value > after }.prefix(limit)))
                }
                return .array(Array(rows.suffix(limit)))

            case ("message", "goto_reply"):
                return ["anchor": .number(Double(Self.stamp(3))), "messages": .array(Array(rows.prefix(30)))]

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
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == Self.stamp(120) } }

        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        await settle()
        let reply = TackyMessage(["timestamp": .number(Double(Self.stamp(120))), "reply_id": "s3", "reply_to": "ann@example.org"])
        model.gotoReply(reply)
        await waitUntil { await MainActor.run { model.messages.first?.timestamp == Self.stamp(1) } }
        XCTAssertFalse(model.messages.contains { $0.timestamp == Self.stamp(7) })

        store.rows = (1 ... 120).map { Self.row($0) }
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 5])
        await waitUntil { await MainActor.run { model.messages.contains { $0.timestamp == Self.stamp(7) } } }
    }
}

private final class ReplyStore: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [JSONValue]
    init(_ rows: [JSONValue]) { stored = rows }
    var rows: [JSONValue] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
