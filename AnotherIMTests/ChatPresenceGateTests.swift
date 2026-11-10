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
        .state(entry: entry, isRoom: room, isSelfChat: selfChat, messages: messages, askFirst: askFirst)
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
}
