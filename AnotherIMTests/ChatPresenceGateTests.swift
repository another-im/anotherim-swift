@testable import AnotherIM
import XCTest

// "Ask to be a contact before messaging": anotherim-js presenceGate's rules.
final class ChatPresenceGateTests: XCTestCase {
    private func entry(subscription: String = "", ask: String = "") -> ChatEntry {
        ChatEntry(["jid": "peer@example.org", "subscription": .string(subscription), "ask": .string(ask)])
    }

    private func sent(_ status: String, reason: String = "") -> TackyMessage {
        TackyMessage([
            "timestamp": .number(1), "is_outgoing": .bool(true), "server_status": .string(status),
            "fail_reason": .string(reason), "content": ["body": "hi"]
        ])
    }

    private func gate(_ entry: ChatEntry?, _ messages: [TackyMessage] = [], askFirst: Bool, room: Bool = false, selfChat: Bool = false) -> ChatPresenceGateState {
        .state(
            standing: entry.map { .init(subscription: $0.subscription, ask: $0.ask) },
            isRoom: room,
            isSelfChat: selfChat,
            bounced: ChatPresenceGateState.strangerBounced(messages),
            askFirst: askFirst
        )
    }

    /// anotherim-js issue #177: the gateway delivers, only a bounce asks
    func testAContactBehindAGatewayKeepsTheComposer() {
        let standing = ChatPresenceGateState.Standing(subscription: "none", ask: "")
        let state = { (bounced: Bool) in
            ChatPresenceGateState.state(standing: standing, isRoom: false, isSelfChat: false, bounced: bounced, askFirst: true, behindGateway: true)
        }
        XCTAssertEqual(state(false), .open)
        XCTAssertEqual(state(true), .bounced)
        XCTAssertEqual(ChatPresenceGateState.state(standing: standing, isRoom: false, isSelfChat: false, bounced: false, askFirst: true), .ask)
    }

    func testOffKeepsTheComposerForStrangers() {
        XCTAssertEqual(gate(entry(), askFirst: false), .open)
    }

    func testOnAsksAStrangerAndWaitsOnARequest() {
        XCTAssertEqual(gate(entry(), askFirst: true), .ask)
        XCTAssertEqual(gate(entry(subscription: "from"), askFirst: true), .ask)
        XCTAssertEqual(gate(entry(ask: "subscribe"), askFirst: true), .waiting)
    }

    func testAGrantRoomsAndTheSelfChatAreOpen() {
        XCTAssertEqual(gate(entry(subscription: "to"), askFirst: true), .open)
        XCTAssertEqual(gate(entry(subscription: "both"), askFirst: true), .open)
        XCTAssertEqual(gate(entry(), askFirst: true, room: true), .open)
        XCTAssertEqual(gate(entry(), askFirst: true, selfChat: true), .open)
        XCTAssertEqual(gate(nil, askFirst: true), .open)
    }

    func testABounceAsksEvenWithTheSwitchOff() {
        let bounced = [sent("failed", reason: "policy-violation")]
        XCTAssertEqual(gate(entry(), bounced, askFirst: false), .bounced)
        XCTAssertEqual(gate(entry(ask: "subscribe"), bounced, askFirst: false), .waiting)
        XCTAssertEqual(gate(entry(), [sent("failed", reason: "policy-violation"), sent("delivered")], askFirst: false), .open)
        XCTAssertEqual(gate(entry(), [sent("failed", reason: "service-unavailable")], askFirst: false), .open)
        XCTAssertEqual(gate(entry(), [sent("failed", reason: "policy-violation"), sent("")], askFirst: false), .bounced)
    }

    func testAContactsWindowIsNotScanned() {
        var scanned = false
        let state = ChatPresenceGateState.state(
            standing: .init(subscription: "both", ask: ""),
            isRoom: false,
            isSelfChat: false,
            bounced: { scanned = true; return true }(),
            askFirst: true
        )
        XCTAssertEqual(state, .open)
        XCTAssertFalse(scanned)
    }
}

/// The standing the gate reads for an open chat: the chat row's, else the
/// roster's for a stranger with no row, read again when the roster is.
@MainActor
final class ChatPresenceStandingTests: XCTestCase {
    private let account = "me@example.org"
    private let peer = "ann@example.org"

    private func model(rows: Locked<[JSONValue]>, roster: [JSONValue]) async throws -> (ChatViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "blocking list", "message history": return []
            case "chatlist get": return .array(rows.value)
            case "roster get": return .array(roster)
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatViewModel(appEnv: env, owner: try BareJID(account), peer: try BareJID(peer))
        Task { await model.start() }
        return (model, transport)
    }

    func testAStrangerWithNoChatRowStandsAsTheRosterSays() async throws {
        let (model, _) = try await model(rows: Locked([]), roster: [])
        await waitUntil { await MainActor.run { model.subscriptionStanding != nil } }
        XCTAssertEqual(model.subscriptionStanding, .init(subscription: "none", ask: ""))
        model.stop()

        let (asked, _) = try await self.model(rows: Locked([]), roster: [["jid": .string(peer), "subscription": "none", "ask": "subscribe"]])
        await waitUntil { await MainActor.run { asked.subscriptionStanding != nil } }
        XCTAssertEqual(asked.subscriptionStanding, .init(subscription: "none", ask: "subscribe"))
        asked.stop()
    }

    func testARosterReadWholeReadsTheRowAgain() async throws {
        let rows = Locked<[JSONValue]>([])
        let (model, transport) = try await model(rows: rows, roster: [])
        await waitUntil { await MainActor.run { model.subscriptionStanding != nil } }
        rows.value = [["jid": .string(peer), "subscription": "both", "ask": ""]]
        transport.emit("roster", "Changed", ["acc": .string(account), "action": "clear"])
        await waitUntil { await MainActor.run { model.subscriptionStanding?.subscription == "both" } }
        XCTAssertEqual(model.entry?.subscription, "both")
        model.stop()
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
