import XCTest
@testable import AnotherIM

@MainActor
final class VerifyRefusalTests: XCTestCase {
    /// libtacky's own words for each refusal (verify.tcl, omemo.tcl `TrustUriPins`)
    func testAnOwnDevicesRefusedCodeIsToldAsItIs() {
        let unreadable = "Couldn’t read that code. Use the one on your other device"
        let failed = "Couldn’t verify. Try again"
        for (words, line) in [
            ("BAD_URI: not a code", unreadable),
            ("BAD_URI: the code names no JID", unreadable),
            ("BAD_URI: a broken escape", unreadable),
            ("BAD_URI: the code carries no key", unreadable),
            ("BAD_URI: the code's secret is malformed", unreadable),
            ("BAD_URI: not a trust message URI: no keys", unreadable),
            ("BAD_URI: the URI's keys are eu.siacs.conversations.axolotl's, and only OMEMO 2's are read", unreadable),
            ("BAD_URI: the code is another account's", "This code is from another account. Use the one on your other device"),
            ("BAD_URI: the code is from another verification", "This code is from another verification. Use the one shown now"),
            ("KEY_MISMATCH: the code's key is not the one pinned for device 7", "The code has another key. Check that it is the right device"),
            ("KEY_MISMATCH: the code does not trust the key pinned for device 7", "The code has another key. Check that it is the right device"),
            ("NO_SESSION: the verification ended", "This verification ended. Close it and start again"),
            ("NOT_READY: this device has no OMEMO identity yet", failed),
            ("database is locked", failed)
        ] {
            XCTAssertEqual(VerifyOwnDevice.scanError(TackyError.backend(words)), line, words)
        }
        XCTAssertEqual(VerifyOwnDevice.scanError(TackyError.timeout(module: "verify", method: "scan")), failed)
    }
}
