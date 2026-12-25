import Foundation
import XCTest
@testable import AnotherIM

/// `AppPushTitle` and the rooms the mirror keeps (GROUPCHATS-SPEC.md §3.6):
/// a group's push names the author and the group; a contact's full JID is
/// left alone.
final class RoomPushTitleTests: XCTestCase {
    private let rooms: Set<String> = ["team@conf.example.org"]

    private func title(_ sender: String) -> String {
        AppPushTitle.title(forSender: sender, isRoom: { self.rooms.contains($0.lowercased()) })
    }

    func testOccupantsOfAKnownRoomNameTheNickAndTheGroup() {
        XCTAssertEqual(title("team@conf.example.org/Anna Smith"), "Anna Smith · team")
        XCTAssertEqual(title("Team@Conf.example.org/a/b"), "a/b · Team", "a nick may hold a slash")
        XCTAssertEqual(title("team@conf.example.org/"), "team")
    }

    func testAContactsFullJIDIsNotTakenForARoom() {
        XCTAssertEqual(title("ann@example.org/Conversations.xyz"), "ann@example.org/Conversations.xyz")
        XCTAssertEqual(title("Anna"), "Anna", "a display name")
        XCTAssertEqual(title(" ann@example.org "), "ann@example.org")
        XCTAssertEqual(title("Anna/Ben"), "Anna/Ben", "a name with a slash is not a JID")
        XCTAssertEqual(title(""), "")
    }

    func testNamesLoseBidiOverridesAndZeroWidthSpaces() {
        XCTAssertEqual(title("team@conf.example.org/An\u{202E}na"), "Anna · team")
        let named = AppPushSummary(account: "ann@x", chat: "bob@x", name: "B\u{200B}ob\u{2066}", nick: nil, count: 1)
        XCTAssertEqual(AppPushTitle.title(for: named, isRoom: { _ in false }), "Bob")
        let room = AppPushSummary(account: "ann@x", chat: "team@x", name: "Team", nick: "\u{202D}Ann", count: 1)
        XCTAssertEqual(AppPushTitle.title(for: room, isRoom: { _ in true }), "Ann · Team")
        XCTAssertEqual(AppPushTitle.contactRequestBody("\u{202E}"), AppPushTitle.contactRequestBody(""))
        XCTAssertEqual(ChatEntry(.object(["jid": .string("bob@x"), "name": .string("Bo\u{202E}b")])).name, "Bob")
        XCTAssertEqual("👨‍👩‍👧 a\tb".withoutInvisibleControls, "👨‍👩‍👧 a\tb", "joiners and tabs stay")
    }

    func testTheMirrorKeepsEachAccountsRooms() throws {
        var mirror = AppMuteMirror()
        XCTAssertFalse(mirror.isRoom("team@conf.example.org"))
        mirror.setRooms(account: "Me@example.org", ["Team@conf.example.org", "team@conf.example.org"])
        mirror.setRooms(account: "other@example.org", ["x@conf.other"])
        XCTAssertTrue(mirror.isRoom("TEAM@conf.example.org"))
        XCTAssertTrue(mirror.isRoom("x@conf.other"))
        XCTAssertEqual(mirror.rooms?["me@example.org"], ["team@conf.example.org"], "lowercased, once")
        mirror.setRooms(account: "me@example.org", [])
        XCTAssertFalse(mirror.isRoom("team@conf.example.org"))
        mirror.setRooms(account: "other@example.org", [])
        XCTAssertEqual(mirror.rooms, ["me@example.org": [], "other@example.org": []], "none is not the same as not known")
    }

    func testTheRoomsAreSilentOnlyWhereNoneWouldAlert() {
        let me = "Me@example.org"
        var mirror = AppMuteMirror()
        XCTAssertFalse(mirror.roomsAreSilent(account: me), "not known")
        mirror.setAll(seconds: nil, on: true)
        XCTAssertFalse(mirror.roomsAreSilent(account: me), "nor under Mute all")
        mirror.setAll(seconds: nil, on: false)
        mirror.setRooms(account: me, [])
        XCTAssertTrue(mirror.roomsAreSilent(account: me))
        XCTAssertFalse(mirror.roomsAreSilent(account: "other@example.org"))

        mirror.setRooms(account: me, ["team@conf.example.org", "den@conf.example.org"])
        mirror.set(account: me, jid: "team@conf.example.org", until: "never")
        XCTAssertFalse(mirror.roomsAreSilent(account: me), "one of two")
        mirror.set(account: me, jid: "den@conf.example.org", until: "never", mentions: true)
        XCTAssertFalse(mirror.roomsAreSilent(account: me), "a mention would alert")
        mirror.setAll(seconds: nil, on: true)
        XCTAssertTrue(mirror.roomsAreSilent(account: me))
        mirror.setAll(seconds: nil, on: false)
        mirror.set(account: me, jid: "den@conf.example.org", until: "2026-01-01T00:00:00Z")
        XCTAssertFalse(mirror.roomsAreSilent(account: me), "its mute is over")
        mirror.set(account: me, jid: "den@conf.example.org", until: "never")
        XCTAssertTrue(mirror.roomsAreSilent(account: me))
    }

    func testAMirrorWrittenBeforeRoomsStillReads() throws {
        let old = #"{"accounts":{"me@example.org":{"a@b":"never"}}}"#
        let mirror = try JSONDecoder().decode(AppMuteMirror.self, from: Data(old.utf8))
        XCTAssertTrue(mirror.isMuted(account: "me@example.org", jid: "a@b"))
        XCTAssertFalse(mirror.isRoom("a@b"))
    }
}
