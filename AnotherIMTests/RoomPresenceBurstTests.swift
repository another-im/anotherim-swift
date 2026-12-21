import Combine
import Foundation
import XCTest
@testable import AnotherIM

// MARK: A big room's join

/// A 500-occupant join as the members page sees it: the room, the authors
/// and the sections it draws from move a few times a second, not once per
/// presence (GROUPCHATS-SPEC.md §0). The page is stood in for by a draw on
/// the next turn after either model announces a change, as SwiftUI draws.
extension RoomViewModelTests {
    func testAFiveHundredOccupantJoinIsDrawnAFewTimes() async throws {
        let (model, transport, _) = try await makeModel()
        // Every nick asked for gets a colour, as the server gives one.
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.module == "color", frame.method == "batch", let token = frame.token else {
                answers?(frame)
                return
            }
            let nicks = frame.args["nicks"].arrayValue.map(\.stringValue)
            transport?.answer(token, .object(Dictionary(uniqueKeysWithValues: nicks.map { ($0, JSONValue.string("#123456")) })))
        }
        await model.start()
        await settle()
        let page = DrawnPage(model)
        defer { page.stop() }
        let colorAsks = transport.calls("color", "batch").count
        let started = ContinuousClock.now
        for index in 0 ..< 500 {
            let nick = JSONValue.string("guest\(index)")
            transport.emit("muc", "Presence", args(["nick": nick, "occupant": ["nick": nick, "role": "participant", "jid": .string("guest\(index)@example.org/x")]]))
        }
        await eventually(timeout: .seconds(30)) { model.state.occupants.count == 502 && model.authors.colors.count == 502 }
        let took = ContinuousClock.now - started
        try await Task.sleep(for: RoomViewModel.steadyGap * 2)
        await settle()
        // A flush every `steadyGap` while it lasts, a frame after its start, and one at the end.
        let flushes = Int(took / RoomViewModel.steadyGap) + 3
        let asks = transport.calls("color", "batch").count - colorAsks
        print("500-occupant join: \(took), room \(page.roomPublishes), authors \(page.authorPublishes), draws \(page.draws), section builds \(page.builds), colour asks \(asks)")
        XCTAssertEqual(model.authors.realJIDs.byNick.count, 502)
        XCTAssertEqual(model.memberRows.count, 502)
        XCTAssertLessThanOrEqual(page.roomPublishes, flushes, "the room, per flush")
        XCTAssertLessThanOrEqual(page.authorPublishes, flushes * 2, "the real JIDs and the colours, per flush")
        XCTAssertLessThanOrEqual(asks, flushes, "one colour ask per flush")
        XCTAssertLessThanOrEqual(page.builds, page.draws, "a draw works the sections out at most once")
        XCTAssertLessThanOrEqual(page.builds, flushes, "the sections, per flush")
    }

    func testAThreeThousandOccupantJoinOverItsMemberListKeepsUp() async throws {
        let (model, transport, _) = try await makeModel()
        let count = 3000
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.module == "muc", frame.method == "members", let token = frame.token else {
                answers?(frame)
                return
            }
            let members = (0 ..< count).map { JSONValue.object(["jid": .string("Guest\($0)@example.org"), "affiliation": "member", "nick": .string("guest\($0)")]) }
            transport?.answer(token, .array([["jid": "me@example.org", "affiliation": "owner"]] + members))
        }
        await model.start()
        await eventually { model.state.members?.count == count + 1 }
        let started = ContinuousClock.now
        for index in 0 ..< count {
            let nick = JSONValue.string("guest\(index)")
            transport.emit("muc", "Presence", args(["nick": nick, "occupant": ["nick": nick, "role": "participant", "affiliation": "member", "jid": .string("guest\(index)@example.org/x")]]))
        }
        await eventually(timeout: .seconds(60)) { model.state.occupants.count == count + 2 }
        let took = ContinuousClock.now - started
        print("\(count)-occupant join over its member list: \(took)")
        XCTAssertEqual(model.state.members?.count, count + 1)
        XCTAssertEqual(model.state.members?.last, TackyTypes.MucMember(affiliation: "member", jid: "guest\(count - 1)@example.org", nick: "guest\(count - 1)"))
        // before the presence was folded in place it took 1.6 s on a loaded mac, after it 0.2 s
        XCTAssertLessThan(took, .seconds(1))
    }

    func testAReconnectsReReadDoesNotHoldTheEvents() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        await settle()
        let answers = transport.onSend
        transport.onSend = { frame in
            // the room's info is not answered: the re-read stays open
            guard frame.module == "muc", frame.method == "room_info" else {
                answers?(frame)
                return
            }
        }
        let reads = transport.calls("muc", "room_info").count
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await eventually { transport.calls("muc", "room_info").count > reads }
        transport.emit("author", "Changed", ["acc": "me@example.org", "chat": "team@conf.example.org?join", "from": "team@conf.example.org/ann", "name": "Anna"])
        await eventually { model.authors.names["team@conf.example.org/ann"] == "Anna" }
        transport.emit("muc", "Presence", args(["nick": "zed", "occupant": ["nick": "zed", "role": "participant"]]))
        transport.emit("muc", "Presence", args(["nick": "kim", "occupant": ["nick": "kim", "role": "participant"]]))
        transport.emit("muc", "Unavailable", args(["occupant": ["nick": "zed"]]))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(model.state.occupants["kim"], "held while the room is read")
        let token = try XCTUnwrap(transport.last("muc", "room_info")?.token)
        transport.answer(token, ["jid": "team@conf.example.org", "fetched": true, "members_only": true, "name": "Team", "moderation": true])
        await eventually { model.state.occupants["kim"] != nil }
        XCTAssertNil(model.state.occupants["zed"], "folded over the snapshot in the order they came")
        XCTAssertEqual(model.state.occupants.count, 3)
    }

    func testABubblesNicksAreSortedOncePerChangeOfTheRoom() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        await eventually { model.state.occupants.count == 2 }
        let body = "@ann and @Bob Smith, not @bob"
        let builds = model.mentionNickBuilds
        for _ in 0 ..< 50 {
            _ = RoomMentions.mentions(in: body, room: model.roomJID, nicks: model.mentionNicks)
        }
        XCTAssertEqual(model.mentionNickBuilds, builds + 1, "fifty bubbles, one sort")
        transport.emit("muc", "Presence", args(["nick": "Bob Smith", "occupant": ["nick": "Bob Smith", "role": "participant"]]))
        await eventually { model.state.occupants["Bob Smith"] != nil }
        let found = RoomMentions.mentions(in: body, room: model.roomJID, nicks: model.mentionNicks)
        XCTAssertEqual(found, RoomMentions.mentions(in: body, room: model.roomJID, nicks: model.state.mentionCandidates.map(\.nick)))
        XCTAssertEqual(found.map(\.uri), ["xmpp:team@conf.example.org/ann", "xmpp:team@conf.example.org/Bob Smith"])
        XCTAssertEqual(model.mentionNickBuilds, builds + 2, "sorted again after the room changed")
        transport.emit("muc", "Presence", args(["nick": "Bob Smith", "occupant": ["nick": "Bob Smith", "role": "participant"]]))
        transport.emit("muc", "Presence", args(["nick": "cy", "occupant": ["nick": "cy", "role": "participant"]]))
        await eventually { model.state.occupants["cy"] != nil }
        _ = model.mentionNicks
        XCTAssertEqual(model.mentionNickBuilds, builds + 3)
    }

    func testAJIDsNameIsLookedUpNotSearched() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        XCTAssertEqual(model.displayName(ofJID: "ann@example.org"), "ann", "a present occupant")
        XCTAssertEqual(model.displayName(ofJID: "ANN@example.org/pc"), "ann", "any case, any device")
        XCTAssertEqual(model.displayName(ofJID: "nobody@example.org"), "nobody@example.org")
        transport.emit("muc", "Presence", args(["nick": "bob", "occupant": ["nick": "bob", "jid": "bob@example.org/x"]]))
        await eventually { model.state.occupants["bob"] != nil }
        XCTAssertEqual(model.displayName(ofJID: "bob@example.org"), "bob", "worked out again after a change")
        transport.emit("muc", "Unavailable", args(["occupant": ["nick": "ann"]]))
        await eventually { model.state.occupants["ann"] == nil }
        XCTAssertEqual(model.displayName(ofJID: "ann@example.org"), "ann", "gone, still a member under the nick")
    }
}

/// The members page in a test: a draw on the next turn after the room or
/// its authors announce a change, several announcements in one turn
/// drawing once, and each draw asking for the sections.
@MainActor
private final class DrawnPage {
    private(set) var roomPublishes = 0
    private(set) var authorPublishes = 0
    private(set) var draws = 0
    private var watches: [AnyCancellable] = []
    private var drawPending = false
    private let model: RoomViewModel
    private let builtBefore: Int

    var builds: Int { model.sectionBuilds - builtBefore }

    init(_ model: RoomViewModel) {
        self.model = model
        builtBefore = model.sectionBuilds
        watches = [
            model.objectWillChange.sink { [weak self] _ in
                self?.roomPublishes += 1
                self?.drawSoon()
            },
            model.authors.objectWillChange.sink { [weak self] _ in
                self?.authorPublishes += 1
                self?.drawSoon()
            }
        ]
    }

    func stop() {
        watches = []
    }

    private func drawSoon() {
        guard !drawPending else { return }
        drawPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            drawPending = false
            draws += 1
            _ = model.memberSections()
        }
    }
}
