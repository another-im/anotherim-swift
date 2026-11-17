import Foundation
import XCTest
@testable import AnotherIM

/// The mute rule (NOTIFY.md §2) as the app applies it twice: on the chat
/// row (`ChatEntry.isMuted(at:)`, the expiry re-checked on the client) and in
/// the mirror the Notification Service Extension reads (`AppMuteMirror`).
/// The twin is `mute (NOTIFY.md §2)` in anotherim-web's `test/quiet.test.ts`.
final class MuteTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let past = "2000-01-01T00:00:00Z"
    private let future = "2999-01-01T00:00:00Z"

    private func entry(_ fields: [String: JSONValue]) -> ChatEntry {
        var row: TackyArgs = ["jid": "reed@example.org", "name": "Reed"]
        for (key, value) in fields {
            row[key] = value
        }
        return ChatEntry(.object(row))
    }

    // MARK: - ChatEntry

    func testARowThatIsNotMutedIsNotMuted() {
        XCTAssertFalse(entry([:]).isMuted(at: now))
        XCTAssertFalse(entry(["muted": 0, "muted_until": ""]).isMuted(at: now))
        // The flag decides: an instant alone does not mute.
        XCTAssertFalse(entry(["muted": 0, "muted_until": .string(future)]).isMuted(at: now))
        XCTAssertFalse(entry(["muted": "0", "muted_until": "never"]).isMuted(at: now))
    }

    func testMutedForeverIsMuted() {
        XCTAssertTrue(entry(["muted": 1, "muted_until": "never"]).isMuted(at: now))
        XCTAssertTrue(entry(["muted": true, "muted_until": "never"]).isMuted(at: now))
        XCTAssertTrue(entry(["muted": "1", "muted_until": "never"]).isMuted(at: now))
        XCTAssertTrue(entry(["muted": 1, "muted_until": "never"]).isMuted())
    }

    func testMutedWithNoInstantIsMuted() {
        XCTAssertTrue(entry(["muted": 1, "muted_until": ""]).isMuted(at: now))
        XCTAssertTrue(entry(["muted": 1]).isMuted(at: now))
    }

    func testMutedUntilAFutureStampIsMuted() {
        XCTAssertTrue(entry(["muted": 1, "muted_until": .string(future)]).isMuted(at: now))
        XCTAssertTrue(entry(["muted": 1, "muted_until": .string(rfc3339(now.addingTimeInterval(3600)))]).isMuted(at: now))
    }

    func testMutedUntilAPastStampIsNotMuted() {
        XCTAssertFalse(entry(["muted": 1, "muted_until": .string(past)]).isMuted(at: now))
        XCTAssertFalse(entry(["muted": 1, "muted_until": .string(rfc3339(now.addingTimeInterval(-1)))]).isMuted(at: now))
        // The instant itself has passed.
        XCTAssertFalse(entry(["muted": 1, "muted_until": .string(rfc3339(now))]).isMuted(at: now))
    }

    func testAnUnreadableStampKeepsTheFlag() {
        XCTAssertTrue(entry(["muted": 1, "muted_until": "soon"]).isMuted(at: now))
    }

    func testMuteExpired() {
        XCTAssertFalse(ChatEntry.muteExpired("", at: now))
        XCTAssertFalse(ChatEntry.muteExpired("never", at: now))
        XCTAssertFalse(ChatEntry.muteExpired(future, at: now))
        XCTAssertTrue(ChatEntry.muteExpired(past, at: now))
        XCTAssertTrue(ChatEntry.muteExpired(rfc3339(now), at: now))
    }

    func testTheRowKeepsTheWireFields() {
        let row = entry(["muted": 1, "muted_until": .string(future), "draft": "half", "draft_ts": "2026-09-25T10:00:00Z", "unread": "3"])
        XCTAssertTrue(row.muted)
        XCTAssertEqual(row.mutedUntil, future)
        XCTAssertEqual(row.draft, "half")
        XCTAssertEqual(row.draftStamp, "2026-09-25T10:00:00Z")
        XCTAssertEqual(row.draftDate, Date(timeIntervalSince1970: 1_790_330_400))
        XCTAssertEqual(row.unread, 3)
        XCTAssertEqual(row.kind, "chat")
    }

    func testWireStampsAreReadAsDates() {
        XCTAssertEqual(dateFromWireStamp(.string(past)), Date(timeIntervalSince1970: 946_684_800))
        XCTAssertEqual(dateFromWireStamp(.string("2000-01-01T00:00:00.500Z"))?.timeIntervalSince1970 ?? 0, 946_684_800.5, accuracy: 0.001)
        XCTAssertEqual(dateFromWireStamp(.string("1700000000")), Date(timeIntervalSince1970: 1_700_000_000))
        // 0 is "unset" on the wire, not the epoch (a row without a draft).
        XCTAssertNil(dateFromWireStamp(.number(0)))
        XCTAssertNil(dateFromWireStamp(.string("0")))
        XCTAssertEqual(dateFromWireStamp(.number(1_700_000_000)), Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(dateFromWireStamp(.number(1_700_000_000_000_000)), Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNil(dateFromWireStamp(.string("")))
        XCTAssertNil(dateFromWireStamp(.string("soon")))
        XCTAssertNil(dateFromWireStamp(.null))
    }

    // MARK: - AppMuteMirror

    func testAnEmptyMirrorMutesNothing() {
        let mirror = AppMuteMirror()
        XCTAssertFalse(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
        XCTAssertTrue(mirror.accounts.isEmpty)
    }

    func testMirrorMutedForever() {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: "never")
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
        XCTAssertFalse(mirror.isMuted(account: "ann@example.org", jid: "mole@example.org", at: now))
        XCTAssertFalse(mirror.isMuted(account: "other@example.org", jid: "reed@example.org", at: now))
        XCTAssertEqual(mirror.accounts, ["ann@example.org": ["reed@example.org": "never"]])
    }

    func testMirrorMutedUntilAFutureStamp() {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: future)
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
        mirror.set(account: "ann@example.org", jid: "mole@example.org", until: rfc3339(now.addingTimeInterval(60)))
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "mole@example.org", at: now))
    }

    func testMirrorMutedUntilAPastStampIsNotMuted() {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: past)
        XCTAssertFalse(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: rfc3339(now))
        XCTAssertFalse(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
    }

    func testMirrorAnEmptyInstantMeansForever() {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: "")
        XCTAssertEqual(mirror.accounts["ann@example.org"]?["reed@example.org"], "never")
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
    }

    func testMirrorLowercasesItsKeys() {
        var mirror = AppMuteMirror()
        mirror.set(account: "Ann@Example.org", jid: "Reed@Example.org", until: "never")
        XCTAssertEqual(mirror.accounts, ["ann@example.org": ["reed@example.org": "never"]])
        XCTAssertTrue(mirror.isMuted(account: "ANN@example.org", jid: "reed@EXAMPLE.org", at: now))
    }

    func testMirrorSetNilRemovesTheEntryAndAnEmptiedAccount() {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: "never")
        mirror.set(account: "ann@example.org", jid: "mole@example.org", until: future)

        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: nil)
        XCTAssertFalse(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "mole@example.org", at: now))
        XCTAssertEqual(mirror.accounts, ["ann@example.org": ["mole@example.org": future]])

        mirror.set(account: "ann@example.org", jid: "mole@example.org", until: nil)
        XCTAssertNil(mirror.accounts["ann@example.org"])
        XCTAssertTrue(mirror.accounts.isEmpty)

        // Removing what is not there is not an error.
        mirror.set(account: "nobody@example.org", jid: "reed@example.org", until: nil)
        XCTAssertTrue(mirror.accounts.isEmpty)
    }

    func testMirrorRoundTripsThroughJSON() throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: "never")
        mirror.set(account: "ann@example.org", jid: "mole@example.org", until: future)
        let data = try JSONEncoder().encode(mirror)
        let decoded = try JSONDecoder().decode(AppMuteMirror.self, from: data)
        XCTAssertEqual(decoded, mirror)
        XCTAssertTrue(decoded.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
    }

    // MARK: - Mute all (Settings → General)

    func testMuteAllForAWhileHoldsUntilItEnds() {
        var mirror = AppMuteMirror()
        XCTAssertFalse(mirror.isAllMuted(at: now))
        mirror.setAll(seconds: 3600, on: true, now: now)
        XCTAssertTrue(mirror.isAllMuted(at: now))
        XCTAssertTrue(mirror.isAllMuted(at: now.addingTimeInterval(3599)))
        XCTAssertFalse(mirror.isAllMuted(at: now.addingTimeInterval(3600)))
        XCTAssertEqual(mirror.allMutedUntil, now.addingTimeInterval(3600))
        // The chats' own mutes are not touched.
        XCTAssertTrue(mirror.accounts.isEmpty)
    }

    func testMuteAllForeverAndOff() {
        var mirror = AppMuteMirror()
        mirror.set(account: "ann@example.org", jid: "reed@example.org", until: "never")
        mirror.setAll(seconds: nil, on: true, now: now)
        XCTAssertEqual(mirror.all, "never")
        XCTAssertTrue(mirror.isAllMuted(at: now.addingTimeInterval(1_000_000_000)))
        XCTAssertNil(mirror.allMutedUntil)

        mirror.setAll(seconds: nil, on: false, now: now)
        XCTAssertNil(mirror.all)
        XCTAssertFalse(mirror.isAllMuted(at: now))
        // A chat muted on its own stays muted.
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
    }

    func testAMirrorWrittenBeforeMuteAllLoadsWithItOff() throws {
        let old = #"{"accounts":{"ann@example.org":{"reed@example.org":"never"}}}"#
        let mirror = try JSONDecoder().decode(AppMuteMirror.self, from: Data(old.utf8))
        XCTAssertNil(mirror.all)
        XCTAssertFalse(mirror.isAllMuted(at: now))
        XCTAssertTrue(mirror.isMuted(account: "ann@example.org", jid: "reed@example.org", at: now))
    }
}
