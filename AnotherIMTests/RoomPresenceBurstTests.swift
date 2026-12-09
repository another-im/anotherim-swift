import Combine
import Foundation
import SwiftUI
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
        XCTAssertEqual(model.authors.realJIDs.count, 502)
        XCTAssertEqual(model.memberRows.count, 502)
        XCTAssertLessThanOrEqual(page.roomPublishes, flushes, "the room, per flush")
        XCTAssertLessThanOrEqual(page.authorPublishes, flushes * 2, "the real JIDs and the colours, per flush")
        XCTAssertLessThanOrEqual(asks, flushes, "one colour ask per flush")
        XCTAssertLessThanOrEqual(page.builds, page.draws, "a draw works the sections out at most once")
        XCTAssertLessThanOrEqual(page.builds, flushes, "the sections, per flush")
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

    func testTheMentionCandidatesFollowAnOccupantJoiningAndLeaving() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        await settle()
        XCTAssertEqual(Set(model.mentionNicks), Set(model.state.mentionCandidates.map(\.nick)))
        XCTAssertFalse(model.mentionNicks.contains("zed"))
        transport.emit("muc", "Presence", args(["nick": "zed", "occupant": ["nick": "zed", "role": "participant"]]))
        await eventually { model.mentionNicks.contains("zed") }
        XCTAssertEqual(Set(model.mentionNicks), Set(model.state.mentionCandidates.map(\.nick)), "the kept list is the room's own")
        XCTAssertEqual(model.mentionCandidates.map(\.nick), model.mentionNicks)
        transport.emit("muc", "Unavailable", args(["occupant": ["nick": "zed"]]))
        await eventually { !model.mentionNicks.contains("zed") }
    }

    func testABubblesAuthorValuesFollowANameAndAColourButNotAnAddress() {
        let authors = RoomAuthorsModel(room: "team@conf.example.org")
        let message = TackyMessage([
            "timestamp": .number(1), "from_jid": "team@conf.example.org/ann", "nick": "ann",
            "reply_id": "r1", "reply_author_jid": "team@conf.example.org/bob"
        ])
        let model = ChatBubbleModel(ChatMessageContainerItem(
            message: message,
            config: .init(senderDisplayName: "ann", showsSenderName: true, showsAvatar: true, reservesAvatarSpace: true, isHighlighted: false)
        ))
        let author = { ChatBubbleAuthor(model, isGroupChat: true, authors: authors) }
        let before = author()
        XCTAssertEqual(before.name, "ann")
        XCTAssertNil(before.color)

        authors.setRealJIDs(["ann": "ann@example.org", "zed": "zed@example.org"])
        XCTAssertEqual(author(), before, "a join that shows an address leaves the bubble as it was")

        authors.setName("Anna", for: "team@conf.example.org/ann")
        authors.mergeColors(["ann": "#112233", "bob": "#445566"])
        XCTAssertEqual(author().name, "Anna")
        XCTAssertEqual(author().color, Color(hexString: "#112233"))
        XCTAssertEqual(author().quoteColor, Color(hexString: "#445566"))
        XCTAssertNotEqual(author(), before)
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
