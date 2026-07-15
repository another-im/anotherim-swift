@testable import AnotherIM
import AnotherXMPPC
import XCTest

final class MessageTimelineTests: XCTestCase {
    func testTimelineKeyUsesStableLocalIDAsFinalTieBreaker() throws {
        let dialogJID = try BareJID("friend@example.org")
        let first = message(
            localID: "a",
            dialogJID: dialogJID,
            clientTimestamp: 10,
            serverTimestamp: 20,
            archiveSequence: 5
        )
        let second = message(
            localID: "b",
            dialogJID: dialogJID,
            clientTimestamp: 10,
            serverTimestamp: 20,
            archiveSequence: 5
        )

        XCTAssertEqual([second, first].sorted { $0.timelineKey < $1.timelineKey }.map(\.localID), ["a", "b"])
    }

    func testTimelinePrefersServerTimestampAndArchiveSequence() throws {
        let dialogJID = try BareJID("friend@example.org")
        let newest = message(
            localID: "newest",
            dialogJID: dialogJID,
            clientTimestamp: 100,
            serverTimestamp: 300,
            archiveSequence: 2
        )
        let oldest = message(
            localID: "oldest",
            dialogJID: dialogJID,
            clientTimestamp: 500,
            serverTimestamp: 200,
            archiveSequence: 1
        )

        XCTAssertEqual([newest, oldest].sorted { $0.timelineKey < $1.timelineKey }.map(\.localID), ["oldest", "newest"])
    }

    func testMergeReplacesExistingSnapshotWithoutChangingIdentity() throws {
        let dialogJID = try BareJID("friend@example.org")
        let pending = message(
            localID: "stable-id",
            dialogJID: dialogJID,
            clientTimestamp: 100,
            serverTimestamp: 0,
            archiveSequence: 0,
            delivery: .pending
        )
        let sent = message(
            localID: "stable-id",
            dialogJID: dialogJID,
            clientTimestamp: 100,
            serverTimestamp: 120,
            archiveSequence: 2,
            delivery: .sent
        )

        let merged = mergeMessageSnapshots([pending], with: [sent])

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.localID, "stable-id")
        XCTAssertEqual(merged.first?.delivery, .sent)
    }

    func testAllMessageKindsRemainRepresentable() {
        XCTAssertEqual(MessageKind(AXC_MESSAGE_KIND_CHAT), .chat)
        XCTAssertEqual(MessageKind(AXC_MESSAGE_KIND_NORMAL), .normal)
        XCTAssertEqual(MessageKind(AXC_MESSAGE_KIND_GROUPCHAT), .groupchat)
        XCTAssertEqual(MessageKind(AXC_MESSAGE_KIND_HEADLINE), .headline)
        XCTAssertEqual(MessageKind(AXC_MESSAGE_KIND_ERROR), .error)
        XCTAssertEqual(MessageKind(AXC_MESSAGE_KIND_UNKNOWN), .unknown)
    }

    private func message(
        localID: String,
        dialogJID: BareJID,
        clientTimestamp: Int64,
        serverTimestamp: Int64,
        archiveSequence: Int64,
        delivery: MessageDeliveryState = .received
    ) -> MessageSnapshot {
        MessageSnapshot(
            localID: localID,
            dialogJID: dialogJID,
            source: .direct,
            direction: .inbound,
            kind: .chat,
            encryption: .none,
            delivery: delivery,
            fromJID: dialogJID.rawValue,
            toJID: "owner@example.org",
            body: "body",
            clientTimestamp: clientTimestamp,
            serverTimestamp: serverTimestamp,
            archiveSequence: archiveSequence
        )
    }
}
