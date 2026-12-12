import UIKit
import XCTest
@testable import AnotherIM

/// A tap on the version copies it with libtacky's, the system and the device (item 49).
final class AppVersionTests: XCTestCase {
    func testTheReportHasTheVersionsTheSystemAndTheDevice() {
        let lines = AppVersion.report.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], AppVersion.version)
        XCTAssertEqual(lines[1], AppVersion.tacky)
        XCTAssertTrue(lines[2].contains(","), lines[2])
    }

    @MainActor
    func testTheReportIsCopiedToTheGeneralPasteboard() {
        UIPasteboard.general.string = ""
        XCTAssertEqual(AppVersion.copyReport(), String(localized: "Settings.about.versionCopied", defaultValue: "Copied"))
        XCTAssertEqual(UIPasteboard.general.string, AppVersion.report)
    }
}
