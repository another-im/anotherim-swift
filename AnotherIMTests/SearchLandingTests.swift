import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class SearchLandingTests: XCTestCase {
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

    func testTheReadPointAnsweredAfterTheHitLeavesTheReaderOnIt() async throws {
        let rows = (1 ... 120).map { Self.row($0) }
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                return .array(Array(rows.suffix(frame.args["limit"].intValue)))

            case ("message", "goto"):
                let date = frame.args["date"].int64Value
                let older = rows.filter { $0["timestamp"].int64Value <= date }.suffix(25)
                let newer = rows.filter { $0["timestamp"].int64Value > date }.prefix(25)
                return ["anchor": .number(Double(date)), "messages": .array(Array(older) + Array(newer))]

            case ("message", "own_read"):
                // answered by hand below, after the hit's page
                return nil

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        let entry = ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]))
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry)
        model.landingTimestamp = Self.stamp(60)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        await waitUntil { await MainActor.run { model.highlightedTimestamp == Self.stamp(60) } }

        let token = try XCTUnwrap(transport.calls("message", "own_read").first?.token)
        transport.answer(token, ["timestamp": .number(Double(Self.stamp(10))), "unread": 110])
        await settle()
        try? await Task.sleep(for: .milliseconds(600))

        let dates = transport.calls("message", "goto").map { $0.args["date"].int64Value }
        XCTAssertEqual(dates, [Self.stamp(60)], "no jump to the read point")
        XCTAssertNotEqual(model.scrollRequest?.id, ChatScreenItem.newMessagesID)
        XCTAssertTrue(model.messages.contains { $0.timestamp == Self.stamp(60) })
    }
}
