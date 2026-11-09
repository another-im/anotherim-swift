import Foundation
import XCTest
@testable import AnotherIM

/// The backend's `message` frames folded into `XMPPEvent`.
final class MessageEventTests: XCTestCase {
    private func kind(_ name: String, _ args: [String: JSONValue]) -> XMPPEventKind {
        var all = args
        all["acc"] = "me@example.org"
        return XMPPEvent(TackyEvent(module: "message", name: name, args: .object(all))).kind
    }

    func testAnExpiredMessageIsRemovedFromItsChat() {
        // libtacky sends `<Expired>` instead of `<Retracted>` for a
        // disappearing message's end when no history is kept.
        XCTAssertEqual(
            kind("<Expired>", ["jid": "ann@example.org", "timestamp": 1_762_500_000_000_000]),
            .messageRemoved(jid: "ann@example.org", timestamp: 1_762_500_000_000_000)
        )
        XCTAssertEqual(
            kind("Removed", ["jid": "ann@example.org", "timestamp": 7]),
            .messageRemoved(jid: "ann@example.org", timestamp: 7)
        )
    }

    func testDeletedRowsGoByTheirIDs() {
        // `message delete` (Delete for Me) answers with `<Deleted>`, naming
        // the rows by their own ids, not their timestamps.
        XCTAssertEqual(
            kind("<Deleted>", ["jid": "ann@example.org", "ids": ["r1", "r2"]]),
            .messageDeleted(jid: "ann@example.org", ids: ["r1", "r2"])
        )
    }

    func testAContactsChangedCardNamesThem() {
        let event = TackyEvent(module: "vcard", name: "Changed", args: ["acc": "me@example.org", "jid": "ann@example.org"])
        XCTAssertEqual(XMPPEvent(event).kind, .vcardChanged(jid: "ann@example.org"))
    }
}
