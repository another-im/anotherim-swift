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

    func testAKeylessDeviceIsNotOfferedTrust() {
        let device = OMEMODevice(row("undecided", fingerprint: ""))
        XCTAssertFalse(device.hasKey)
        XCTAssertEqual(device.choices, [.undecided, .untrusted])
        XCTAssertEqual(device.trust, .undecided)

        let keyed = OMEMODevice(row("undecided", fingerprint: "ab"))
        XCTAssertEqual(keyed.choices, OMEMOTrustChoice.allCases)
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
