import XCTest
@testable import AnotherIM

/// a muji call's `<State>` carries how each leg stands; the room keeps it so the call screen reads them again
final class GroupCallLegsTests: XCTestCase {
    private let roomJID = "room@conf.example"

    private func stateEvent(_ legs: [(nick: String, leg: String)]) -> GroupCallEvent {
        let participants: [JSONValue] = legs.map { .object(["nick": .string($0.nick), "leg": .string($0.leg), "jid": "", "joined": true, "reason": "", "stream": "", "video": false]) }
        return .state(TackyTypes.GroupcallStateEvent(fromWire: .object([
            "acc": "me@example.org", "jid": "call@conf", "chat": .string(roomJID), "phase": "live",
            "participants": .array(participants), "count": 2, "hosted": false, "camera": false, "video": false
        ])))
    }

    func testALegThatMovesChangesTheRoomsCallAndLeavingClearsIt() {
        var state = RoomState(room: roomJID, account: "me@example.org")
        state.apply(GroupCallEvent.joined(room: "call@conf", chat: roomJID))
        XCTAssertTrue(state.apply(stateEvent([("ann", "connecting")])))
        XCTAssertTrue(state.apply(stateEvent([("ann", "active")])), "connecting to active is news for the screen")
        XCTAssertEqual(state.call.legs, ["ann": "active"])
        state.apply(GroupCallEvent.changed(room: "call@conf", chat: roomJID, active: true, count: 3, joined: true))
        XCTAssertEqual(state.call.legs, ["ann": "active"], "a count change keeps them")
        state.apply(GroupCallEvent.left(room: "call@conf", chat: roomJID, reason: "left"))
        XCTAssertEqual(state.call.legs, [:])
    }
}
