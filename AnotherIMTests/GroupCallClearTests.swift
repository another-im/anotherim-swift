import Foundation
import XCTest
@testable import AnotherIM

/// A Muji call never goes unencrypted without the user's yes (`GroupCallClear`): the refusal that is a
/// question, the mid-call warning that asks, and the call marked unencrypted once something went so.
final class GroupCallClearTests: XCTestCase {
    private let roomJID = "room@conf.example"

    func testTheEncryptionRefusalIsTold() {
        XCTAssertTrue(GroupCallClear.isRefusal(TackyError.backend(
            "the contact's client cannot encrypt a call, and it does not go unencrypted unless you allow it"
        )))
        XCTAssertTrue(GroupCallClear.isRefusal("TACKY GROUPCALL ENCRYPTED"))
        XCTAssertFalse(GroupCallClear.isRefusal(TackyError.backend("not connected")))
        XCTAssertFalse(GroupCallClear.isRefusal(TackyError.notRunning))
    }

    func testOnlyAnUnsealedLegInACallOfThreeAsks() {
        XCTAssertTrue(GroupCallClear.asksMidCall(code: "unsealed", kind: "", count: 3))
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "unsealed", kind: "", count: 2), "a call of two: the toast says it")
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "unencrypted", kind: "", count: 3))
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "unsealed", kind: "muxvoice", count: 3), "a Muji call's alone")
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "", kind: "", count: 5))
    }

    func testAWarningsCodeKindAndNickAreRead() {
        let event = GroupCallEvent.from(TackyEvent(module: "groupcall", name: "Warning", args: [
            "acc": "me@example.org", "jid": "call@conf", "reason": "no omemo", "code": "unsealed", "nick": "dino"
        ]))
        XCTAssertEqual(event, .warning(room: "call@conf", reason: "no omemo", code: "unsealed", kind: "", nick: "dino"))
    }

    func testAnUnencryptedWarningMarksTheCallUntilItEnds() {
        var state = RoomState(room: roomJID, account: "me@example.org")
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        XCTAssertFalse(state.call.unencrypted)
        XCTAssertTrue(state.apply(GroupCallEvent.warning(room: "call@conf", reason: "sent in the clear", code: "unencrypted")))
        XCTAssertTrue(state.call.unencrypted)
        state.apply(GroupCallEvent.changed(room: "call@conf", chat: roomJID, active: true, count: 4, joined: true))
        XCTAssertTrue(state.call.unencrypted, "a count change keeps it")
        state.apply(GroupCallEvent.left(room: "call@conf", chat: roomJID, reason: "left"))
        XCTAssertFalse(state.call.unencrypted)
    }

    func testAVoiceChannelsWarningDoesNotMarkIt() {
        var state = RoomState(room: roomJID, account: "me@example.org")
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        state.apply(GroupCallEvent.warning(room: "call@conf", reason: "x", code: "unencrypted", kind: "muxvoice"))
        XCTAssertFalse(state.call.unencrypted)
    }
}
