import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class RoomEchoTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let roomJID = try! BareJID("team@conference.example.org") // swiftlint:disable:this force_try
    private nonisolated static let stamp: Int64 = 1_780_000_000_000_000
    private var hold: ChatScreenHold?

    override func tearDown() async throws {
        hold?.disappeared()
        hold = nil
    }

    private nonisolated static func row(serverID: String) -> JSONValue {
        [
            "timestamp": .number(Double(Self.stamp)), "id": "r1", "is_outgoing": true,
            "jid": "team@conference.example.org?join", "from_jid": "team@conference.example.org/me",
            "server_id": .string(serverID), "server_status": "", "content": ["type": "text", "body": "hi"]
        ]
    }

    func testOurRoomMessageCanBeRetractedOnceTheEchoConfirmsIt() async throws {
        let serverID = Locked("")
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                return [Self.row(serverID: serverID.value)]

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        let model = ChatViewModel(appEnv: env, owner: owner, peer: roomJID, entry: nil, isRoom: true)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        XCTAssertFalse(model.canRetract(model.messages[0]), "no stanza-id before the echo")

        serverID.value = "room-sid"
        transport.emit("message", "Confirmed", [
            "acc": "me@example.org", "jid": "team@conference.example.org?join",
            "timestamp": .number(Double(Self.stamp)), "newtimestamp": .number(Double(Self.stamp)), "server_status": ""
        ])
        await waitUntil { await MainActor.run { model.messages.first?.serverID == "room-sid" } }
        XCTAssertTrue(model.canRetract(model.messages[0]))
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
