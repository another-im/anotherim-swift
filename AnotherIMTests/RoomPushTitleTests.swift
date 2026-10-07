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
        XCTAssertNil(mirror.rooms, "nothing left, nothing written")
    }

    func testAMirrorWrittenBeforeRoomsStillReads() throws {
        let old = #"{"accounts":{"me@example.org":{"a@b":"never"}}}"#
        let mirror = try JSONDecoder().decode(AppMuteMirror.self, from: Data(old.utf8))
        XCTAssertTrue(mirror.isMuted(account: "me@example.org", jid: "a@b"))
        XCTAssertFalse(mirror.isRoom("a@b"))
    }
}
