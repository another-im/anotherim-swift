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

    func testAGroupStoredWithSpacesIsFoundUnderItsName() throws {
        // Another client stored " Friends": headed Friends, and drawn there.
        let items = [try item("a@x", [" Friends"]), try item("b@x", ["Friends", "Work "])]
        let sections = ContactGroups.sections(items)
        XCTAssertEqual(sections.map(\.key), [.group("Friends"), .group("Work")])
        XCTAssertEqual(sections.map(\.items.count), [2, 1], "nobody drawn nowhere")
        XCTAssertEqual(ContactGroups.members(of: "Friends", in: items).count, 2)
        XCTAssertEqual(
            ContactGroups.writes(.rename(from: "Friends", to: "Mates"), items: items),
            [ContactGroups.Write(jid: try BareJID("a@x"), groups: ["Mates"]), ContactGroups.Write(jid: try BareJID("b@x"), groups: ["Mates", "Work"])]
        )
        XCTAssertEqual(ContactGroups.apply(.remove("Friends"), to: [" Friends", "Work"]), ["Work"], "deleted, it does not come back")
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

    // MARK: - The list's model

    private struct ListHarness {
        let model: ContactsListViewModel
        let transport: FakeTransport
        let runtime: XMPPRuntime
        let owner: BareJID
    }

    @MainActor
    private func listModel() async throws -> ListHarness {
        let account = "me@example.org"
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "roster get": return [["jid": "a@x", "subscription": "both", "groups": [" Friends"]], ["jid": "b@x", "subscription": "both", "groups": []]]
            case "blocking list": return []
            case "nick get": return ""
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        try await runtime.start()
        let model = ContactsListViewModel(appEnv: env)
        await model.activate()
        return ListHarness(model: model, transport: transport, runtime: runtime, owner: try BareJID(account))
    }

    @MainActor
    func testTheModelKeepsTheSectionsAndTheGroupNames() async throws {
        let harness = try await listModel()
        let (model, owner) = (harness.model, harness.owner)
        XCTAssertEqual(model.groupSections(for: owner).map(\.key), [.group("Friends"), .ungrouped])
        XCTAssertEqual(model.groupSections(for: owner).first?.items.map(\.jid.rawValue), ["a@x"], "\" Friends\" is Friends")
        XCTAssertEqual(model.groupNames(for: owner), ["Friends"])
        model.searchString = "b@"
        XCTAssertEqual(model.groupSections(for: owner).map(\.key), [.ungrouped], "as the search leaves them")
        XCTAssertEqual(model.groupNames(for: owner), ["Friends"], "the menus' groups whatever the search")
        model.deactivate()
    }

    @MainActor
    func testAChangeIsDrawnAsSentAndDroppedWhenItCannotGo() async throws {
        let harness = try await listModel()
        let (model, transport, runtime, owner) = (harness.model, harness.transport, harness.runtime, harness.owner)
        let other = try BareJID("b@x")

        // Offline: nothing goes, the list stays the roster, and it is said.
        await model.changeGroups(.add("Work"), owner: owner, jids: [other])
        XCTAssertTrue(transport.calls("roster", "item").isEmpty)
        XCTAssertEqual(model.groupNames(for: owner), ["Friends"])
        XCTAssertNotEqual(model.changingPhase, .idle)

        transport.emit("conn", "State", ["acc": .string(owner.rawValue), "state": "connected"])
        await waitUntil { await runtime.state(for: owner) == .ready }
        await model.changeGroups(.add("Work"), owner: owner, jids: [other])
        XCTAssertEqual(transport.last("roster", "item")?.args, ["acc": .string(owner.rawValue), "jid": "b@x", "groups": ["Work"]])
        XCTAssertEqual(model.groupNames(for: owner), ["Friends", "Work"], "drawn as asked until the roster shows it")
        model.deactivate()
    }

    /// Asking to see a contact from the list leaves their name and groups alone, as their page does
    @MainActor
    func testAskingForPresenceFromTheListIsSubscribeAlone() async throws {
        let harness = try await listModel()
        let (model, transport, runtime, owner) = (harness.model, harness.transport, harness.runtime, harness.owner)
        transport.emit("conn", "State", ["acc": .string(owner.rawValue), "state": "connected"])
        await waitUntil { await runtime.state(for: owner) == .ready }
        await model.requestSubscription(owner: owner, jid: try BareJID("a@x"))
        XCTAssertEqual(transport.last("roster", "subscribe")?.args, ["acc": .string(owner.rawValue), "jid": "a@x"])
        XCTAssertNil(transport.last("roster", "add"), "their groups and name are not written again")
        model.deactivate()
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
