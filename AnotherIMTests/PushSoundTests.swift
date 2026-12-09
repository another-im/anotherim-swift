import Foundation
import XCTest
@testable import AnotherIM

/// Which message pushes ring in the Notification Service Extension
/// (`AppPushSound`): the summary's `mention`, `silent` and `quiet` flags
/// (anotherim-server's mod_apush) against the mute mirror's levels.
final class PushSoundTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let account = "ann@example.org"
    private let room = "lounge@conference.example.org"

    private func summary(mention: Bool = false, silent: Bool = false, quiet: Bool = false) -> AppPushSummary {
        var value = AppPushSummary(account: account, chat: room, name: "Lounge", nick: "reed", count: 1)
        value.isMention = mention
        value.isSilent = silent
        value.isQuiet = quiet
        return value
    }

    private func rings(_ summary: AppPushSummary, _ mirror: AppMuteMirror) -> Bool {
        AppPushSound.rings(summary, mirror: mirror, account: account, chat: room, at: now)
    }

    func testAChatOnAllMessagesRings() {
        XCTAssertTrue(rings(summary(), AppMuteMirror()))
        XCTAssertTrue(rings(summary(mention: true), AppMuteMirror()))
    }

    func testAMentionRingsInARoomOnMentionsOnly() {
        var mirror = AppMuteMirror()
        mirror.set(account: account, jid: room, until: "never", mentions: true)
        XCTAssertTrue(rings(summary(mention: true), mirror))
        // Anything else there is silent (the server pushes only mentions).
        XCTAssertFalse(rings(summary(), mirror))
    }

    func testOffIsSilentMentionsIncluded() {
        var mirror = AppMuteMirror()
        mirror.set(account: account, jid: room, until: "never")
        XCTAssertFalse(rings(summary(mention: true), mirror))
        XCTAssertFalse(rings(summary(), mirror))
    }

    func testATimedMentionsOnlyThatEndedRingsAgain() {
        var mirror = AppMuteMirror()
        mirror.set(account: account, jid: room, until: "2000-01-01T00:00:00Z", mentions: true)
        XCTAssertTrue(rings(summary(), mirror))
    }

    func testQuietIsSilentAndAMentionThereRings() {
        // mod_apush flags a quiet chat's push quiet and silent, a mention
        // there mention alone.
        XCTAssertFalse(rings(summary(silent: true, quiet: true), AppMuteMirror()))
        XCTAssertFalse(rings(summary(quiet: true), AppMuteMirror()))
        XCTAssertTrue(rings(summary(mention: true), AppMuteMirror()))
    }

    func testAMessageSentQuietlyIsSilentEvenAsAMention() {
        XCTAssertFalse(rings(summary(silent: true), AppMuteMirror()))
        XCTAssertFalse(rings(summary(mention: true, silent: true), AppMuteMirror()))
    }

    func testMuteAllSilencesMentionsToo() {
        var mirror = AppMuteMirror()
        mirror.setAll(seconds: nil, on: true, now: now)
        XCTAssertFalse(rings(summary(mention: true), mirror))
        mirror.set(account: account, jid: room, until: "never", mentions: true)
        XCTAssertFalse(rings(summary(mention: true), mirror))
    }

    func testTheMirrorKeepsAndDropsTheMentionsLevel() throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "Ann@Example.org", jid: "Lounge@Conference.example.org", until: "never", mentions: true)
        XCTAssertTrue(mirror.letsMentionsThrough(account: account, jid: room))
        XCTAssertEqual(mirror.mentions, [account: [room]])

        let decoded = try JSONDecoder().decode(AppMuteMirror.self, from: JSONEncoder().encode(mirror))
        XCTAssertEqual(decoded, mirror)

        // Muted with nothing let through, then unmuted: the level goes.
        mirror.set(account: account, jid: room, until: "never")
        XCTAssertFalse(mirror.letsMentionsThrough(account: account, jid: room))
        XCTAssertNil(mirror.mentions)
        mirror.set(account: account, jid: room, until: "never", mentions: true)
        mirror.set(account: account, jid: room, until: nil, mentions: true)
        XCTAssertFalse(mirror.letsMentionsThrough(account: account, jid: room))
        XCTAssertNil(mirror.mentions)

        mirror.set(account: account, jid: room, until: "never", mentions: true)
        mirror.clear(account: account)
        XCTAssertNil(mirror.mentions)
        XCTAssertTrue(mirror.accounts.isEmpty)
    }

    func testAMirrorWrittenBeforeLevelsSilencesEveryMute() throws {
        let old = #"{"accounts":{"ann@example.org":{"lounge@conference.example.org":"never"}}}"#
        let mirror = try JSONDecoder().decode(AppMuteMirror.self, from: Data(old.utf8))
        XCTAssertNil(mirror.mentions)
        XCTAssertFalse(rings(summary(mention: true), mirror))
    }

    func testTheSummaryReadsItsFlags() throws {
        let flagged = #"{"v":2,"kind":"message","account":"ann@example.org","chat":"lounge@conference.example.org","nick":"reed","count":1,"mention":true}"#
        guard case .summary(let mention) = try AppPushPayload(json: Data(flagged.utf8)) else {
            return XCTFail("not a summary")
        }
        XCTAssertTrue(mention.isMention)
        XCTAssertFalse(mention.isSilent)
        XCTAssertFalse(mention.isQuiet)

        let quiet = #"{"v":2,"kind":"message","account":"ann@example.org","chat":"reed@example.org","count":2,"quiet":true,"silent":true}"#
        guard case .summary(let quieted) = try AppPushPayload(json: Data(quiet.utf8)) else {
            return XCTFail("not a summary")
        }
        XCTAssertFalse(quieted.isMention)
        XCTAssertTrue(quieted.isSilent)
        XCTAssertTrue(quieted.isQuiet)

        let plain = #"{"v":2,"kind":"message","account":"ann@example.org","chat":"reed@example.org","count":1,"mention":false}"#
        guard case .summary(let none) = try AppPushPayload(json: Data(plain.utf8)) else {
            return XCTFail("not a summary")
        }
        XCTAssertFalse(none.isMention || none.isSilent || none.isQuiet)
    }

    func testARoomRowOnMentionsOnlyLetsMentionsThrough() {
        let row = ChatEntry(.object(["jid": "lounge@conference.example.org?join", "kind": "muc", "muted": 1, "notify": "mentions"]))
        XCTAssertTrue(row.letsMentionsThrough)
        let off = ChatEntry(.object(["jid": "lounge@conference.example.org?join", "kind": "muc", "muted": 1, "notify": "none"]))
        XCTAssertFalse(off.letsMentionsThrough)
        let contact = ChatEntry(.object(["jid": "reed@example.org", "muted": 1, "notify": "mentions"]))
        XCTAssertFalse(contact.letsMentionsThrough)
    }
}
