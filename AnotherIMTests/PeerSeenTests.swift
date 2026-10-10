import Foundation
import XCTest
@testable import AnotherIM

/// The chat header's presence line (PeerSeen), case for case anotherim-js's
/// `test/idle.test.ts`: Online under five minutes of idle time or while the
/// contact types or is in the chat, away for a day, extended away after;
/// the words their status text first, else "Online", "Last seen …".
final class PeerSeenTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_201_600) // 2026-10-05 12:00 UTC
    private let active = PeerSeen.activeSeconds
    private let away = PeerSeen.awaySeconds

    private func ago(_ seconds: TimeInterval) -> Int64 {
        Int64((now.timeIntervalSince1970 - seconds) * 1_000_000)
    }

    private func show(_ show: String, _ idle: Int64, engaged: Bool = false) -> String {
        PeerSeen.seenShow(show, idleSince: idle, now: now, engaged: engaged)
    }

    private func text(_ show: String, _ idle: Int64, status: String = "", engaged: Bool = false) -> String {
        PeerSeen.seenText(show, status: status, idleSince: idle, now: now, engaged: engaged)
    }

    func testAnOnlinePresenceWithNoIdleTimeIsRecentAndThePresenceOtherwise() {
        XCTAssertEqual(show("available", 0), "recent")
        XCTAssertEqual(show("chat", 0), "recent")
        XCTAssertEqual(show("away", 0), "away")
    }

    func testOnlineUnderFiveMinutesWhateverThePresenceThenAwayThenExtendedAway() {
        XCTAssertEqual(show("available", ago(active - 1)), "available")
        XCTAssertEqual(show("away", ago(1)), "available")
        XCTAssertEqual(show("available", ago(active)), "away")
        XCTAssertEqual(show("chat", ago(away - 1)), "away")
        XCTAssertEqual(show("available", ago(away)), "xa")
    }

    func testOnlineWhileTheyTypeOrAreInTheChat() {
        XCTAssertEqual(show("available", 0, engaged: true), "available")
        XCTAssertEqual(show("away", ago(away * 2), engaged: true), "available")
    }

    func testDoNotDisturbAndOfflineStay() {
        XCTAssertEqual(show("dnd", ago(away * 2)), "dnd")
        XCTAssertEqual(show("dnd", 0, engaged: true), "dnd")
        XCTAssertEqual(show("offline", ago(away * 2)), "offline")
    }

    func testTheWordsAreTheStatusTextFirst() {
        XCTAssertEqual(text("available", ago(away * 2), status: "at work"), "at work")
    }

    func testTheWordsAreTheIdleTimeWithoutOne() {
        XCTAssertEqual(text("available", ago(60)), "Online")
        XCTAssertEqual(text("available", ago(12 * 60)), "Last seen 12 minutes ago")
        XCTAssertEqual(text("available", ago(3 * 3600)), "Last seen 3 hours ago")
        XCTAssertEqual(text("available", ago(away - 60)), "Last seen 23 hours ago")
        let later = text("available", ago(away + 60))
        XCTAssertTrue(later.hasPrefix("Last seen "), later)
        XCTAssertNotEqual(later, "Last seen recently")
        XCTAssertEqual(text("away", 0), "Away")
        XCTAssertEqual(text("offline", 0), "Offline")
    }

    func testLastSeenRecentlyWithNoIdleTimeAndOnlineWhileTyping() {
        XCTAssertEqual(text("available", 0), "Last seen recently")
        XCTAssertEqual(text("available", 0, engaged: true), "Online")
    }

    func testTheToneFollowsTheSeenShow() {
        XCTAssertEqual(PeerSeen.tone("available"), .good)
        XCTAssertEqual(PeerSeen.tone("recent"), .recent)
        XCTAssertEqual(PeerSeen.tone("away"), .busy)
        XCTAssertEqual(PeerSeen.tone("xa"), .bad)
        XCTAssertEqual(PeerSeen.tone("dnd"), .bad)
        XCTAssertEqual(PeerSeen.tone("offline"), .off)
    }

    func testAWireShowOutsideTheFiveIsOffline() {
        XCTAssertEqual(PeerSeen.show("available"), "available")
        XCTAssertEqual(PeerSeen.show(""), "offline")
        XCTAssertEqual(PeerSeen.show("unavailable"), "offline")
    }

    func testTheDeviceUsedLastLeads() {
        func row(_ resource: String, _ show: String, _ idle: Int64) -> PeerSeen.Resource {
            PeerSeen.Resource(resource: resource, show: show, status: "", idleSince: idle)
        }
        let rows = [
            row("desk", "available", ago(3 * 3600)),
            row("gone", "offline", 0),
            row("phone", "away", 0),
            row("laptop", "available", ago(10 * 60)),
            row("tablet", "chat", 0)
        ]
        XCTAssertEqual(rows.sorted(by: PeerSeen.byLastInteraction).map(\.resource), ["tablet", "phone", "laptop", "desk", "gone"])
    }
}
