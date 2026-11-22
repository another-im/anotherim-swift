import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class ForwardPageRetryTests: XCTestCase {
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

    func testAFailedForwardPageIsAskedAgainAtTheBottom() async throws {
        let rows = (1 ... 120).map { Self.row($0) }
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                let limit = frame.args["limit"].intValue
                if frame.args["after"].int64 != nil {
                    // forward pages are answered by hand
                    return nil
                }
                return .array(Array(rows.suffix(limit)))

            case ("message", "goto"):
                let date = frame.args["date"].int64Value
                let older = rows.filter { $0["timestamp"].int64Value <= date }.suffix(25)
                let newer = rows.filter { $0["timestamp"].int64Value > date }.prefix(25)
                return ["anchor": .number(Double(date)), "messages": .array(Array(older) + Array(newer))]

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
        model.goto(timestamp: Self.stamp(30))
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == Self.stamp(55) } }

        model.setAtBottom(false)
        model.setAtBottom(true)
        await waitUntil { await MainActor.run { transport.calls("message", "history").contains { $0.args["after"].int64 != nil } } }
        let first = try XCTUnwrap(transport.calls("message", "history").last { $0.args["after"].int64 != nil }?.token)
        transport.fail(first, "timeout")
        await settle()

        model.setAtBottom(false)
        model.setAtBottom(true)
        await waitUntil { await MainActor.run { transport.calls("message", "history").filter { $0.args["after"].int64 != nil }.count == 2 } }
    }
}
