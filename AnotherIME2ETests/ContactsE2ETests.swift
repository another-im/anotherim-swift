import Foundation
import XCTest
@testable import AnotherIM

/// Presence subscriptions between testman001 and testman052 (issue #8), put back as they were.
final class ContactsE2ETests: E2ETestCase {
    func testASubscriptionAskedAndApprovedPutsEachInTheOthersRoster() async throws {
        let session = try await session()
        let before = try await session.rosterSnapshot()
        print("e2e: roster before: \(String(describing: before.mine)), \(String(describing: before.theirs))")
        addTeardownBlock {
            try await session.restoreRoster(before)
        }
        if before.mine != nil || before.theirs != nil {
            try await session.forgetEachOther()
        }

        try await session.befriend()

        let after = try await session.rosterSnapshot()
        XCTAssertEqual(after.mine?.subscription, "both")
        XCTAssertEqual(after.theirs?.subscription, "both")
    }

    // Issue #8: `roster add` is a roster set the backend sends without
    // listening for the answer, then a subscribe. A set the server refuses
    // (RFC 6121 2.1.2.2: duplicate groups are a bad-request) leaves the item
    // the subscribe made, without the name asked for, and nothing says so.
    func testARosterAddTheServerRefusesIsReported() async throws {
        let session = try await session()
        let api = await session.api
        let me = session.first
        let nobody = "e2e-nobody-\(UUID().uuidString.prefix(8).lowercased())@another.im"
        let name = "E2E refused"
        addTeardownBlock {
            await api.rosterRemove(me, jid: nobody)
        }
        let mark = await session.mark()

        await api.backend.notify(TackyWire.Roster.add(acc: me, jid: nobody, groups: ["e2e", "e2e"], name: name))
        let error = try? await session.waitFor("an error about the roster add", since: mark, timeout: .seconds(10)) { event -> String? in
            guard event.account == nil || event.account?.rawValue == me, case .backendError(let text) = event.kind, text.contains("roster") else { return nil }
            return text
        }
        let item = try await eventually("\(nobody) in the roster") { () async throws -> RosterItem? in
            try await api.rosterGet(me).first { $0.jid == nobody }
        }
        print("e2e: roster add with duplicate groups: error \(error ?? "none"), item \(item)")
        if error == nil, item.name == name {
            throw XCTSkip("the server took the roster set with duplicate groups: no refusal to observe")
        }
        if error == nil {
            XCTExpectFailure("#8: the refused roster set is not reported (RosterModule `item` sends its iq with no -command)")
        }
        XCTAssertNotNil(error, "no event reported the refused roster set of \(nobody); the item is \(item)")
    }
}
