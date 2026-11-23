import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class RoomWalkRefillTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let roomJID = try! BareJID("team@conference.example.org") // swiftlint:disable:this force_try
    private nonisolated static let room = "team@conference.example.org?join"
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
            "jid": .string(room), "from_jid": "team@conference.example.org/ann",
            "server_status": "sent", "content": ["type": "text", "body": "hi"]
        ]
    }

    // the room's peek stored its newest rows and closed its bracket; its walk, in line, fills the span under them later
    func testARoomOpenedBetweenItsPeekAndItsWalkIsReadAgainWhenTheWalkEnds() async throws {
        let store = WalkStore((Array(1 ... 30) + Array(81 ... 120)).map { Self.row($0) })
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

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        let model = ChatViewModel(appEnv: env, owner: owner, peer: roomJID, entry: nil, isRoom: true)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == Self.stamp(120) } }
        XCTAssertFalse(model.messages.contains { $0.timestamp == Self.stamp(50) })

        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": .string(Self.room)])
        store.rows = (1 ... 120).map { Self.row($0) }
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": .string(Self.room), "count": 50])
        await waitUntil { await MainActor.run { model.messages.contains { $0.timestamp == Self.stamp(50) } } }
    }
}

private final class WalkStore: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [JSONValue]
    init(_ rows: [JSONValue]) { stored = rows }
    var rows: [JSONValue] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
