import Foundation
import XCTest
@testable import AnotherIM

/// The roster groups in Contacts (backport WP5, web's
/// `views/contacts-sheet.ts`): the sections, the changes each menu asks
/// for, and the `roster item` frame that carries them.
final class ContactGroupsTests: XCTestCase {
    private func item(_ jid: String, _ groups: [String], name: String? = nil) throws -> RosterContactSnapshot {
        RosterContactSnapshot(jid: try BareJID(jid), name: name, subscription: .both, ask: .none, approved: false, groups: groups)
    }

    // MARK: - Sections

    func testGroupsAreSortedWithNoGroupLastAndAContactInTwoGroupsInBoth() throws {
        let items = [
            try item("erik@example.se", ["Work", "climbing"]),
            try item("lena@example.org", ["Friends"]),
            try item("mari@example.org", []),
            try item("noor@example.net", ["Friends", " "])
        ]
        let sections = ContactGroups.sections(items)
        XCTAssertEqual(sections.map(\.key), [.group("climbing"), .group("Friends"), .group("Work"), .ungrouped])
        XCTAssertEqual(sections.map(\.items.count), [1, 2, 1, 1], "the counts the headings show")
        XCTAssertEqual(sections[1].items.map(\.jid.rawValue), ["lena@example.org", "noor@example.net"])
        XCTAssertEqual(sections.last?.group, nil)
        XCTAssertEqual(ContactGroups.names(items), ["climbing", "Friends", "Work"], "a blank group is none")
    }

    func testARosterWithoutGroupsIsOnePlainList() throws {
        let items = [try item("a@x", []), try item("b@x", [])]
        XCTAssertEqual(ContactGroups.sections(items), [ContactGroups.Section(key: .ungrouped, items: items)])
        XCTAssertEqual(ContactGroups.sections([try item("a@x", ["Only"])]).map(\.key), [.group("Only")], "no empty No group")
    }

    // MARK: - Changes

    func testEachMenuMakesTheContactsWholeListOfGroups() {
        XCTAssertEqual(ContactGroups.apply(.add("Work"), to: ["Friends"]), ["Friends", "Work"])
        XCTAssertEqual(ContactGroups.apply(.add("Work"), to: ["Work"]), ["Work"])
        XCTAssertEqual(ContactGroups.apply(.move("Work"), to: ["Friends", "Family"]), ["Work"])
        XCTAssertEqual(ContactGroups.apply(.remove("Friends"), to: ["Friends", "Family"]), ["Family"])
        XCTAssertEqual(ContactGroups.apply(.rename(from: "Friends", to: "Mates"), to: ["Friends", "Work"]), ["Mates", "Work"])
        XCTAssertEqual(ContactGroups.apply(.rename(from: "Friends", to: "Work"), to: ["Friends", "Work"]), ["Work"], "renamed into a group they are in: once")
    }

    func testOnlyTheContactsAChangeChangesAreWritten() throws {
        let items = [
            try item("a@x", ["Friends"]),
            try item("b@x", ["Friends", "Work"]),
            try item("c@x", ["Work"])
        ]
        XCTAssertEqual(
            ContactGroups.writes(.remove("Friends"), items: ContactGroups.members(of: "Friends", in: items)),
            [ContactGroups.Write(jid: try BareJID("a@x"), groups: []), ContactGroups.Write(jid: try BareJID("b@x"), groups: ["Work"])],
            "Delete group…: the members lose it and stay in the roster"
        )
        XCTAssertEqual(ContactGroups.writes(.add("Work"), items: items).map(\.jid.rawValue), ["a@x"])
        XCTAssertEqual(ContactGroups.writes(.move("Work"), items: [items[2]]), [], "already there alone")
    }

    // MARK: - The frame

    func testAGroupChangeIsRosterItemWithTheWholeListAndNoName() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        await api.rosterSetGroups("me@example.org", jid: "a@x", groups: ["Friends", "Work"])
        await api.rosterSetGroups("me@example.org", jid: "b@x", groups: [])
        await settle()

        let frames = transport.calls("roster", "item")
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.first?.args, ["acc": "me@example.org", "jid": "a@x", "groups": ["Friends", "Work"]])
        XCTAssertNil(frames.first?.token, "a notify")
        XCTAssertEqual(frames.last?.args, ["acc": "me@example.org", "jid": "b@x", "groups": []], "an empty list takes them out of every group")
        XCTAssertNil(transport.last("roster", "add"), "no presence asked for")
    }
}
