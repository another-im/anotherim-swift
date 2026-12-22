import XCTest
@testable import AnotherIM

/// Whether a peer is rung, asked about first or not offered (anotherim-js
/// state/call-reach.ts): the contact page's Call tile and the chat
/// header's call button read the chat row through it.
final class CallReachTests: XCTestCase {
    private let me = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func reach(_ fields: [String: JSONValue], connected: Bool = true) -> CallReach {
        var row: [String: JSONValue] = ["jid": "ann@example.org", "source": "roster"]
        row.merge(fields) { $1 }
        return CallReach(ChatEntry(.object(row)), owner: me, connected: connected)
    }

    func testACallableContactIsRungAtOnce() {
        XCTAssertEqual(reach(["callable": true, "presence": "available"]), .ready)
    }

    func testAContactWithNothingOnlineIsAskedAboutFirst() {
        XCTAssertEqual(reach([:]), .offline)
        XCTAssertEqual(reach(["presence": ""]), .offline)
    }

    func testAContactOnlineWhoseDevicesTakeNoCallIsNotRung() {
        XCTAssertEqual(reach(["presence": "away"]), .unreachable)
    }

    func testNobodyIsRungWhileOurAccountIsDown() {
        XCTAssertEqual(reach(["callable": true], connected: false), .unreachable)
        XCTAssertEqual(reach([:], connected: false), .unreachable)
        XCTAssertEqual(CallReach(nil, owner: me, connected: true), .unreachable)
    }

    func testOnlyAContactOfOursIsRungUnseen() {
        XCTAssertEqual(reach(["source": "free"]), .unreachable)
        XCTAssertEqual(reach(["bot": true]), .unreachable)
        XCTAssertEqual(reach(["matrix": ["gateway": true]]), .unreachable)
        XCTAssertEqual(reach(["source": "free", "callable": true]), .ready)
    }

    func testRoomsPrivateAndSecretChatsAndOurselvesAreNeverRung() {
        XCTAssertEqual(reach(["jid": "team@conference.example.org?join", "groupchat": true, "callable": true]), .unreachable)
        XCTAssertEqual(reach(["jid": "team@conference.example.org/ann", "pm": true]), .unreachable)
        XCTAssertEqual(reach(["jid": "ann@example.org/phone", "kind": "secret"]), .unreachable)
        XCTAssertEqual(reach(["kind": "mtproto"]), .unreachable)
        XCTAssertEqual(reach(["jid": "me@example.org", "callable": true]), .unreachable)
        XCTAssertEqual(reach(["self": true]), .unreachable)
    }
}
