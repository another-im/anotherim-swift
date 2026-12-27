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

    /// a message's menu puts the keyboard away and takes the whole screen and the keys
    func testAMenuOverADismissedKeyboardHasTheScreenAndTheKeys() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let place = KitWindowFrame()
        let field = UITextField()
        let opener = UIWindow(windowScene: scene)
        opener.rootViewController = UIHostingController(rootView: Color.clear.background(KitWindowFrameProbe(frame: place)))
        opener.makeKeyAndVisible()
        defer { opener.isHidden = true }
        opener.rootViewController?.view.addSubview(field)
        XCTAssertTrue(field.becomeFirstResponder())
        try await Task.sleep(for: .seconds(0.5))
        let cover = KitMenuCover()
        Self.tellKeyboard(CGRect(x: 0, y: opener.bounds.height - 336, width: opener.bounds.width, height: 336))
        defer { Self.tellKeyboard(.zero) }
        XCTAssertGreaterThan(KitScreenKeyboard.cover(of: opener), 0)
        KitScreenKeyboard.dismiss(in: opener)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(KitScreenKeyboard.cover(of: opener), 0)
        var closed = false
        let menu = KitLiftOverlay(
            source: CGRect(x: 12, y: 200, width: 280, height: 60),
            entries: [.item(KitMenuItem(id: "0", title: "Line"))], onDismiss: { closed = true }, lifted: { Color.red }
        )
        cover.open(menu, environment: place.environment, in: opener) {}
        defer { cover.close() }
        try await Task.sleep(for: .seconds(0.5))
        let over = try XCTUnwrap(scene.windows.first { $0 !== opener && $0.windowLevel == opener.windowLevel + 0.5 })
        XCTAssertTrue(over.isKeyWindow)
        let host = try XCTUnwrap(over.rootViewController)
        XCTAssertEqual(host.additionalSafeAreaInsets.bottom, 0)
        let escape = try XCTUnwrap(host.keyCommands?.first { $0.input == UIKeyCommand.inputEscape }?.action)
        host.perform(escape)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertTrue(closed, "Esc closes it")
        cover.close()
        XCTAssertFalse(field.isFirstResponder, "the keyboard does not come back by itself")
    }

    private static func tellKeyboard(_ frame: CGRect) {
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: frame])
    }
}
