@testable import AnotherIM
import XCTest

final class AppLayoutTests: XCTestCase {
    func testAPhoneIsAlwaysMobile() {
        XCTAssertEqual(AppLayout.resolve(device: .phone, size: CGSize(width: 393, height: 852)), .mobile)
        XCTAssertEqual(AppLayout.resolve(device: .phone, size: CGSize(width: 932, height: 430)), .mobile)
    }

    func testAnIPadIsADeskOnlyHeldSideways() {
        XCTAssertEqual(AppLayout.resolve(device: .pad, size: CGSize(width: 1180, height: 820)), .desktop)
        XCTAssertEqual(AppLayout.resolve(device: .pad, size: CGSize(width: 820, height: 1180)), .mobile)
        // Sideways in Split View, its share narrower than the web's breakpoint.
        XCTAssertEqual(AppLayout.resolve(device: .pad, size: CGSize(width: 694, height: 600)), .mobile)
    }

    func testAMacWindowIsADeskWhileWideEnough() {
        XCTAssertEqual(AppLayout.resolve(device: .mac, size: CGSize(width: 720, height: 900)), .desktop)
        XCTAssertEqual(AppLayout.resolve(device: .mac, size: CGSize(width: 719, height: 500)), .mobile)
    }

    func testThePadlockIsInTheComposerOnlyOnThePhone() {
        XCTAssertTrue(AppLayout.mobile.padlockInComposer)
        XCTAssertFalse(AppLayout.desktop.padlockInComposer)
    }
}
