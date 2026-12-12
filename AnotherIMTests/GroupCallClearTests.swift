import Foundation
import XCTest
@testable import AnotherIM

/// A Muji call never goes unencrypted without the user's yes (libtacky
/// 1.3.0-rc9, `GroupCallClear`): the refusal that is a question, the
/// mid-call warning that asks, and `<State>`'s `unencrypted` on the room.
/// Written blind on 2026-11-30 (TACKY-MIGRATION.md §13).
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
        XCTAssertTrue(GroupCallClear.asksMidCall(code: "unsealed", kind: nil, count: 3))
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "unsealed", kind: nil, count: 2), "a call of two: the toast says it")
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "unencrypted", kind: nil, count: 3))
        XCTAssertFalse(GroupCallClear.asksMidCall(code: "unsealed", kind: "muxvoice", count: 3), "a Muji call's alone")
        XCTAssertFalse(GroupCallClear.asksMidCall(code: nil, kind: nil, count: 5))
    }

    private func stateEvent(jid: String, phase: String, unencrypted: Bool?, kind: String? = nil) -> GroupCallEvent {
        var args: [String: JSONValue] = [
            "acc": "me@example.org", "jid": .string(jid), "chat": .string(roomJID), "phase": .string(phase),
            "participants": [], "count": 3, "hosted": false, "camera": false, "video": false
        ]
        if let unencrypted { args["unencrypted"] = .bool(unencrypted) }
        if let kind { args["kind"] = .string(kind) }
        return .state(TackyTypes.GroupcallStateEvent(fromWire: .object(args)))
    }

    func testStateUnencryptedFoldsUntilTheCallEnds() {
        var state = RoomState(room: roomJID, account: "me@example.org")
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        XCTAssertFalse(state.call.unencrypted)
        XCTAssertTrue(state.apply(stateEvent(jid: "call@conf", phase: "live", unencrypted: true)))
        XCTAssertTrue(state.call.unencrypted)
        state.apply(GroupCallEvent.changed(room: "call@conf", chat: roomJID, active: true, count: 4, joined: true))
        XCTAssertTrue(state.call.unencrypted, "a count change keeps it")
        state.apply(GroupCallEvent.left(room: "call@conf", chat: roomJID, reason: "left"))
        XCTAssertFalse(state.call.unencrypted)
    }

    func testAVoiceChannelsStateIsNotFolded() {
        var state = RoomState(room: roomJID, account: "me@example.org")
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        state.apply(stateEvent(jid: "call@conf", phase: "live", unencrypted: true, kind: "muxvoice"))
        XCTAssertFalse(state.call.unencrypted)
    }

    @MainActor
    func testAMuxChannelOffersNoWayOutOfEncryption() {
        let channel = TackyTypes.OmemoRoomStatus(fromWire: ["channel": true, "enabled": true, "eligible": true, "offered": false])
        let room = TackyTypes.OmemoRoomStatus(fromWire: ["channel": false, "enabled": true, "eligible": true, "offered": true])
        XCTAssertFalse(ChatScreen.offersEncryptionOff(channel))
        XCTAssertFalse(ChatScreen.offersPlaintextFallback(channel))
        XCTAssertTrue(ChatScreen.offersEncryptionOff(room))
        XCTAssertTrue(ChatScreen.offersPlaintextFallback(room))
        XCTAssertTrue(ChatScreen.offersEncryptionOff(nil), "a 1:1 chat")
        XCTAssertTrue(ChatScreen.offersPlaintextFallback(nil))
    }
}
