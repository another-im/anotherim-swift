@preconcurrency import WebRTC
import XCTest
@testable import AnotherIM

/// "Hide my IP address from contacts" (`ice_relay_only`, libtacky 1.2.13):
/// createPeer's `relayOnly` is the ICE transport policy relay with no
/// public STUN in its place (WebRTCWrapper), and the privacy row knows
/// whether the servers have a relay (RelayAvailability).
final class RelayOnlyTests: XCTestCase {
    private func command(_ args: JSONValue) -> MediaHostCommand {
        MediaHostCommand(op: "createPeer", pc: "pc1", args: args)
    }

    func testRelayOnlyIsTheRelayPolicy() throws {
        let turn = try XCTUnwrap(ICEServerSpec(wire: "turn:u:p@turn.example.org:3478?transport=udp"))
        let relayed = WebRTCWrapper.makeConfiguration([turn], relayOnly: command(["relayOnly": true]).relayOnly)
        XCTAssertEqual(relayed.iceTransportPolicy, .relay)
        XCTAssertEqual(relayed.iceServers.flatMap(\.urlStrings), ["turn:turn.example.org:3478?transport=udp"])

        let direct = WebRTCWrapper.makeConfiguration([turn], relayOnly: command([:]).relayOnly)
        XCTAssertEqual(direct.iceTransportPolicy, .all)
    }

    func testPublicStunOnlyWhenNotRelayOnly() {
        XCTAssertEqual(WebRTCWrapper.makeICEServers([], relayOnly: false).count, 2)
        XCTAssertTrue(WebRTCWrapper.makeICEServers([], relayOnly: true).isEmpty)
    }

    // MARK: - The servers' relays

    func testATurnServiceIsFoundInEitherShapeOfTheAnswer() {
        XCTAssertTrue(RelayAvailability.hasTurn(["stun:example.org:3478", "turns:u:p@example.org:5349"]))
        XCTAssertTrue(RelayAvailability.hasTurn("stun:example.org:3478 {turn:u:p@example.org:3478?transport=udp}"))
        XCTAssertFalse(RelayAvailability.hasTurn(["stun:example.org:3478"]))
        XCTAssertFalse(RelayAvailability.hasTurn(""))
        XCTAssertFalse(RelayAvailability.hasTurn(.null))
    }

    func testTheCoverOfTheOnlineAccounts() {
        XCTAssertEqual(RelayAvailability.cover([]), .unknown)
        XCTAssertEqual(RelayAvailability.cover([true, true]), .all)
        XCTAssertEqual(RelayAvailability.cover([true, false]), .some)
        XCTAssertEqual(RelayAvailability.cover([false]), .none)
    }

    @MainActor
    func testTheRowSaysWhatTheSwitchWouldDo() {
        XCTAssertEqual(PrivacySettingsScreen.relayOnlySubtitle(.none), "Your server has no relay for calls.")
        XCTAssertEqual(PrivacySettingsScreen.relayOnlySubtitle(.some), "Calls fail on accounts whose server has no relay.")
        XCTAssertEqual(PrivacySettingsScreen.relayOnlySubtitle(.all), "Calls and direct files go through your server.")
    }
}
