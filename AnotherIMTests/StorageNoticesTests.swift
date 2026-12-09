import Foundation
import XCTest
@testable import AnotherIM

/// `StorageNotices`: a store found plaintext at start, and the accounts' stores at their one-time work.
@MainActor
final class StorageNoticesTests: XCTestCase {
    private func event(_ name: String, _ args: [String: JSONValue] = [:]) -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "storage", name: name, args: .object(args)))
    }

    func testAPlaintextStoreFoundAtStartIsToldUntilTheLockIsSetUp() {
        let notices = StorageNotices()
        notices.handle(event("FoundPlaintext", ["keyrings": ["accounts.keys"]]))
        XCTAssertTrue(notices.foundPlaintext)
        XCTAssertEqual(notices.movedKeyrings, ["accounts.keys"])
        notices.plaintextHandled()
        XCTAssertFalse(notices.foundPlaintext)
        XCTAssertEqual(notices.movedKeyrings, [])
    }

    func testStorageInfoSaysWhatAnEventBeforeTheAppListenedSaid() {
        let notices = StorageNotices()
        notices.take(StorageLockInfo(["slots": [], "foundPlaintext": true]))
        XCTAssertTrue(notices.foundPlaintext)
        let other = StorageNotices()
        other.take(StorageLockInfo(["slots": []]))
        XCTAssertFalse(other.foundPlaintext)
    }

    func testAnUpgradeIsTrackedPerAccountUntilItIsOver() {
        let notices = StorageNotices()
        notices.handle(event("Upgrading", ["acc": "ann@example.org", "done": 0, "total": 2, "step": "index"]))
        notices.handle(event("Upgrading", ["acc": "bob@example.org", "done": 1, "total": 2, "step": "index"]))
        XCTAssertTrue(notices.isUpgrading)
        XCTAssertEqual(notices.upgradeFraction, 0.25)
        XCTAssertEqual(notices.upgrades[try BareJID("bob@example.org")]?.fraction, 0.5)
        notices.handle(event("Upgraded", ["acc": "ann@example.org", "step": "index"]))
        notices.handle(event("Upgraded", ["acc": "bob@example.org", "step": "index"]))
        XCTAssertFalse(notices.isUpgrading)
    }
}
