import XCTest
@testable import AnotherIM

// A device whose key is not in yet (BUG_89_omemo_trust_no_key_silent,
// BUG_89_omemo_pending_distrust_shown_undecided): no fingerprint, no Trust,
// and a refusal made meanwhile (`pending`) shown as the device's trust.
final class OMEMODeviceTests: XCTestCase {
    private func row(_ trust: String, fingerprint: String, pending: String = "") -> OmemoTrustRow {
        OmemoTrustRow(["device": 424_242, "trust": .string(trust), "active": true,
            "fingerprint": .string(fingerprint), "pending": .string(pending)])
    }

    func testAKeylessDeviceIsNotOfferedVerify() {
        let device = OMEMODevice(row("undecided", fingerprint: ""))
        XCTAssertFalse(device.hasKey)
        XCTAssertFalse(device.canBeVerified)
        XCTAssertEqual(device.trust, .undecided)

        XCTAssertTrue(OMEMODevice(row("undecided", fingerprint: "ab")).canBeVerified)
        XCTAssertTrue(OMEMODevice(row("untrusted", fingerprint: "ab")).canBeVerified, "a declined device can still be compared")
        XCTAssertFalse(OMEMODevice(row("trusted", fingerprint: "ab")).canBeVerified, "nothing to do for a verified one")
    }

    func testAnOwnDevicesStandingFollowsItsTrust() {
        XCTAssertEqual(OMEMODevice(row("trusted", fingerprint: "ab")).ownStanding, .verified)
        XCTAssertEqual(OMEMODevice(row("undecided", fingerprint: "ab")).ownStanding, .unverified)
        XCTAssertEqual(OMEMODevice(row("untrusted", fingerprint: "ab")).ownStanding, .declined)
        let changed = OmemoTrustRow(["device": 7, "trust": "compromised", "active": true, "fingerprint": "ab", "new_fingerprint": "cd"])
        XCTAssertEqual(OMEMODevice(changed).ownStanding, .keyChanged)
        XCTAssertTrue(OMEMODevice(changed).canBeVerified)
    }

    func testAPendingRefusalReadsAsDontTrust() {
        XCTAssertEqual(OMEMODevice(row("undecided", fingerprint: "", pending: "untrusted")).trust, .untrusted)
        // The device is decided, so it asks for nothing beside a trusted one;
        // alone, nothing is encrypted to anyone and the keys want a look.
        let trusted = OmemoTrustRow(["device": 1, "trust": "trusted", "active": true, "fingerprint": "cd"])
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row("undecided", fingerprint: "", pending: "untrusted"), trusted]), .encrypted)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row("undecided", fingerprint: "", pending: "untrusted")]), .review)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row("undecided", fingerprint: "")]), .review)
    }
}
