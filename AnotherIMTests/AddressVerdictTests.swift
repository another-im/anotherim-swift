import XCTest
@testable import AnotherIM

/// anotherim-js state/identify.ts `vetContact`: what Add does with an address once libtacky said what it is
final class AddressVerdictTests: XCTestCase {
    private let typed = try! BareJID("Someone@Example.org") // swiftlint:disable:this force_try

    private func verdict(_ kind: String, jid: String = "someone@example.org", protocol proto: String = "", reason: String = "") -> AddressVerdict {
        let id = TackyTypes.AddressIdentity(fromWire: [
            "kind": .string(kind), "jid": .string(jid), "protocol": .string(proto), "reason": .string(reason)
        ])
        return AddressVerdict(id, typed: typed)
    }

    func testAPersonAGatewaysUserAndAnythingAskedOfflineAreAddedByTheNormalisedAddress() throws {
        let jid = try BareJID("someone@example.org")
        XCTAssertEqual(verdict("user"), .add(jid))
        XCTAssertEqual(verdict("gateway"), .add(jid))
        XCTAssertEqual(verdict("unknown", jid: ""), .add(typed), "offline: nothing is known against it")
        XCTAssertEqual(verdict("service", jid: "example.org"), .add(try BareJID("example.org")), "a server or component")
    }

    func testARoomIsJoinedNeverAdded() throws {
        XCTAssertEqual(verdict("room", jid: "team@conference.example.org", protocol: "muc"), .room(try BareJID("team@conference.example.org")))
        XCTAssertEqual(verdict("room", jid: "team@mux.example.org", protocol: "mux"), .room(try BareJID("team@mux.example.org")))
        guard case .refuse = verdict("room", jid: "team@mix.example.org", protocol: "mix") else { return XCTFail("a MIX channel cannot be joined") }
    }

    func testWhatCannotBeAContactSaysWhyAndASilentServerAsksFirst() {
        guard case .refuse = verdict("invalid", jid: "") else { return XCTFail("invalid") }
        guard case .refuse = verdict("service", jid: "conference.example.org", protocol: "muc") else { return XCTFail("a room service") }
        guard case .refuse(let notFound) = verdict("unreachable", reason: "remote-server-not-found") else { return XCTFail("not found") }
        XCTAssertTrue(notFound.contains("example.org"))
        guard case .askAnyway(let silent) = verdict("unreachable", reason: "remote-server-timeout") else { return XCTFail("timeout") }
        XCTAssertTrue(silent.contains("example.org"))
    }
}
