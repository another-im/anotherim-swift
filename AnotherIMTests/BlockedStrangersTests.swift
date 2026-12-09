@testable import AnotherIM
import XCTest

final class BlockedStrangersTests: XCTestCase {
    func testASenderIsOneNoticeCountedDismissedAndBounded() throws {
        let me = try BareJID("me@example.org")
        let eve = try BareJID("eve@spam.example")
        var strangers = BlockedStrangers()
        strangers.add(eve, account: me, at: Date(timeIntervalSince1970: 1))
        strangers.add(eve, account: me, at: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(strangers.rows(me).map(\.count), [2])
        XCTAssertEqual(strangers.rows(me).first?.last, Date(timeIntervalSince1970: 2))
        strangers.dismiss(eve, account: me)
        XCTAssertTrue(strangers.rows(me).isEmpty)

        for index in 0...BlockedStrangers.limit {
            strangers.add(try BareJID("s\(index)@spam.example"), account: me, at: Date(timeIntervalSince1970: TimeInterval(index)))
        }
        XCTAssertEqual(strangers.rows(me).count, BlockedStrangers.limit)
        // the one quiet the longest went, never the one just in
        XCTAssertFalse(strangers.rows(me).contains { $0.jid.rawValue == "s0@spam.example" })
        XCTAssertTrue(strangers.rows(me).contains { $0.jid.rawValue == "s\(BlockedStrangers.limit)@spam.example" })
    }

    func testOnlyAStrangersDropIsHeard() {
        let event = { (reason: String) in
            XMPPEvent(TackyEvent(module: "message", name: "<Blocked>", args: [
                "acc": "me@example.org", "from": "eve@spam.example/phone", "reason": .string(reason)
            ]))
        }
        XCTAssertTrue(ChatsListViewModel.wants(event("stranger")))
        XCTAssertFalse(ChatsListViewModel.wants(event("blocked")))
    }
}
