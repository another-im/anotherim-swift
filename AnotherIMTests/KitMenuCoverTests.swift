import SwiftUI
import UIKit
import XCTest
@testable import AnotherIM

/// The own menu stands in a window of its own over the opener's, not presented over it: a presentation hid the keyboard
/// of the field under it and the row under the lifted copy went down with it.
@MainActor
final class KitMenuCoverTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 402, height: 874)

    func testTheMenuStandsClearOfTheKeyboardAboveTheSafeAreasFoot() {
        let keyboard = CGRect(x: 0, y: 538, width: 402, height: 336)
        XCTAssertEqual(KitScreenKeyboard.overlap(keyboard, window: window, safeBottom: 34), 302)
    }

    func testAKeyboardDownOrGoneCoversNothing() {
        XCTAssertEqual(KitScreenKeyboard.overlap(CGRect(x: 0, y: 874, width: 402, height: 336), window: window, safeBottom: 34), 0, "gone below the screen")
        XCTAssertEqual(KitScreenKeyboard.overlap(.zero, window: window, safeBottom: 34), 0, "never shown")
    }

    func testABarNoTallerThanTheSafeAreasFootCoversNothing() {
        XCTAssertEqual(KitScreenKeyboard.overlap(CGRect(x: 0, y: 850, width: 402, height: 24), window: window, safeBottom: 34), 0)
    }

    func testTheMenuOpensInAWindowOverTheOpenersAndLeavesWithIt() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene, let opener = scene.windows.first else { return XCTFail("no window to open over") }
        let presented = opener.rootViewController?.presentedViewController
        let cover = KitMenuCover()
        var closed = false
        cover.open(Color.clear, environment: EnvironmentValues(), in: opener) { closed = true }
        XCTAssertTrue(cover.isOpen)
        let over = scene.windows.filter { $0 !== opener && $0.windowLevel == opener.windowLevel + 0.5 }
        XCTAssertEqual(over.count, 1)
        XCTAssertTrue(opener.rootViewController?.presentedViewController === presented, "nothing presented over the opener")
        cover.close()
        XCTAssertFalse(cover.isOpen)
        XCTAssertTrue(closed)
        XCTAssertTrue(scene.windows.filter { $0.windowLevel == opener.windowLevel + 0.5 }.isEmpty)
    }
}
