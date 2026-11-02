import Foundation
import XCTest
@testable import AnotherIM

/// `RoomAddress` (GROUPCHATS-SPEC.md §1): the room, its `?join` chat and its
/// occupants, and the parsing of what a user types or a link carries.
final class RoomAddressTests: XCTestCase {
    func testRoomTakesTheJoinSuffixTheNickAndTheCaseOff() {
        XCTAssertEqual(RoomAddress.room("Room@Conference.Example.org?join"), "room@conference.example.org")
        XCTAssertEqual(RoomAddress.room("room@conf.example/Anna Smith"), "room@conf.example")
        XCTAssertEqual(RoomAddress.room("  room@conf.example  "), "room@conf.example")
        XCTAssertEqual(RoomAddress.room(""), "")
    }

    func testChatIsBuiltFromAnyForm() {
        XCTAssertEqual(RoomAddress.chat("Room@conf.example"), "room@conf.example?join")
        XCTAssertEqual(RoomAddress.chat("room@conf.example?join"), "room@conf.example?join", "never doubled")
    }

    /// The chat screen matches every `message`/`chatlist` event with this:
    /// a room's events carry `room?join`, its screen keys the chat the same way.
    func testSameChatIgnoresTheJoinSuffixAndCase() {
        XCTAssertTrue(RoomAddress.sameChat("room@conf.example?join", "room@conf.example?join"))
        XCTAssertTrue(RoomAddress.sameChat("Room@Conf.example?join", "room@conf.example"))
        XCTAssertTrue(RoomAddress.sameChat("ann@example.org", "ANN@example.org"))
        XCTAssertFalse(RoomAddress.sameChat("room@conf.example/ann", "room@conf.example?join"), "a private message is another chat")
        XCTAssertFalse(RoomAddress.sameChat("other@conf.example?join", "room@conf.example?join"))
        XCTAssertFalse(RoomAddress.sameChat("", ""), "an event naming no chat matches none")
    }

    func testNickOfOccupantIsEverythingAfterTheFirstSlash() {
        XCTAssertEqual(RoomAddress.nick(ofOccupant: "room@conf/Ann/B"), "Ann/B")
        XCTAssertNil(RoomAddress.nick(ofOccupant: "room@conf"))
        XCTAssertNil(RoomAddress.nick(ofOccupant: "room@conf/"))
    }

    func testLocalpartRules() {
        XCTAssertTrue(RoomAddress.isValidLocalpart("team-room_1"))
        XCTAssertTrue(RoomAddress.isValidLocalpart("команда"))
        for bad in ["", "a b", "a\"b", "a&b", "a'b", "a/b", "a:b", "a<b", "a>b", "a@b", "a\nb", "a\u{0}b"] {
            XCTAssertFalse(RoomAddress.isValidLocalpart(bad), bad)
        }
        XCTAssertTrue(RoomAddress.isValidLocalpart(String(repeating: "a", count: 1023)))
        XCTAssertFalse(RoomAddress.isValidLocalpart(String(repeating: "a", count: 1024)))
        XCTAssertFalse(RoomAddress.isValidLocalpart(String(repeating: "я", count: 512)), "1024 bytes of UTF-8")
    }

    func testRandomLocalpartIsBase32OfTheLengthAsked() {
        var generator = SeededGenerator(seed: 7)
        let one = RoomAddress.randomLocalpart(using: &generator)
        XCTAssertEqual(one.count, 12)
        XCTAssertTrue(one.allSatisfy { "abcdefghijklmnopqrstuvwxyz234567".contains($0) }, one)
        XCTAssertTrue(RoomAddress.isValidLocalpart(one))
        XCTAssertEqual(RoomAddress.randomLocalpart(length: 0, using: &generator).count, 1, "never empty")
        XCTAssertNotEqual(RoomAddress.randomLocalpart(), RoomAddress.randomLocalpart())
    }
}

/// A deterministic generator for the tests that draw random addresses.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
