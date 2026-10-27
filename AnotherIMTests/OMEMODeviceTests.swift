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
        // The chat's line asks for nothing: the device is decided.
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row("undecided", fingerprint: "", pending: "untrusted")]), .encrypted)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row("undecided", fingerprint: "")]), .review)
    }
}
