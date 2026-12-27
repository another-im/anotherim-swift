import XCTest
@testable import AnotherIM

// The line under a chat's header, from `omemo is_enabled` and `omemo trust_list`.
final class ChatSecurityStateTests: XCTestCase {
    private func row(_ device: Int, _ trust: String, active: Bool = true, newFingerprint: String = "") -> OmemoTrustRow {
        OmemoTrustRow(["device": .number(Double(device)), "trust": .string(trust), "active": .bool(active),
            "fingerprint": "ab", "new_fingerprint": .string(newFingerprint)])
    }

    func testABridgeIsSaidWhateverOMEMOIsAndNothingBeforeItIsKnown() {
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "trusted")], isBridged: true), .bridged)
        XCTAssertEqual(ChatSecurityState(enabled: nil, devices: nil, isBridged: true), .bridged)
        XCTAssertTrue(ChatSecurityState.bridged.isShown)
        XCTAssertNil(ChatHeaderPadlock(security: .bridged))
        XCTAssertEqual(ChatSecurityState(enabled: false, devices: [], isBridged: nil), .loading)
    }

    func testTheSwitchComesFirst() {
        XCTAssertEqual(ChatSecurityState(enabled: nil, devices: nil), .loading)
        XCTAssertEqual(ChatSecurityState(enabled: false, devices: [row(1, "trusted")]), .disabled)
        // Not encrypted before the list says to whom.
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: nil), .loading)
    }

    func testOnlyActiveDevicesCount() {
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: []), .noDevices)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "undecided", active: false)]), .noDevices)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "trusted"), row(2, "undecided", active: false)]), .encrypted)
    }

    func testAnUndecidedOrChangedKeyAsksForReview() {
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "trusted"), row(2, "undecided")]), .review)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "compromised")]), .review)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "trusted", newFingerprint: "cd")]), .review)
        // Blind trust and a distrusted device need nothing from the reader.
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "blind"), row(2, "untrusted")]), .encrypted)
    }

    func testNoTrustedDeviceIsNotEncrypted() {
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "untrusted")]), .review)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "untrusted"), row(2, "trusted", active: false)]), .review)
        XCTAssertEqual(ChatSecurityState(enabled: true, devices: [row(1, "untrusted"), row(2, "trusted")]), .encrypted)
    }

    func testTheLineIsHiddenWhenEncryptedAndWhileLoading() {
        XCTAssertFalse(ChatSecurityState.encrypted.isShown)
        XCTAssertFalse(ChatSecurityState.loading.isShown)
        XCTAssertTrue(ChatSecurityState.disabled.isShown)
        XCTAssertTrue(ChatSecurityState.noDevices.isShown)
        XCTAssertTrue(ChatSecurityState.review.isShown)
    }
}
