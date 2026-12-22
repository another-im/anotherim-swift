import UIKit
import XCTest

/// A picture pasted into the composer (ChatComposerField) with Cmd-V, on the
/// live server, on an iPad standing for the Mac's keys: it waits in the tray
/// over the field (ComposerTray.swift) and the composer keeps the keys --
/// it takes typing at once, Return sends the picture with the words as its
/// caption, and it takes typing again once the upload's row has come and
/// gone (the Mac, 2026-11-11: after a pasted screenshot nothing could be
/// typed or pasted). The account and the chat of
/// ScrollEngineLiveUITests; the picture is sent to its sender, a test
/// account. Runs only with ANOTHERIM_LIVE_PASTE=1.
@MainActor
final class ComposerPasteLiveUITests: XCTestCase {
    private let user = "ztest-scroll-71428"
    private let password = "Zt-scroll-71428-pw"
    private let sender = "ztest-diag-50192"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testPastedPictureKeepsTheKeys() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANOTHERIM_LIVE_PASTE"] == "1", "set ANOTHERIM_LIVE_PASTE=1")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "a hardware keyboard's Cmd-V and Return, which the iPad stands for")
        let app = XCUIApplication()
        app.launch()
        allowSystemAlerts()
        let unlock = app.buttons["deviceLock.unlock"]
        if unlock.waitForExistence(timeout: 10) {
            unlock.tap()
            XCTAssertTrue(unlock.waitForNonExistence(timeout: 30), "the store opened")
        }
        signIn(app)
        allowSystemAlerts()

        let chat = app.staticTexts[sender]
        XCTAssertTrue(chat.waitForExistence(timeout: 180), "the sender's chat in the list")
        chat.tap()
        let composer = app.textViews.firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 20), "the composer")
        composer.tap()
        // Once more where the system's questions on a fresh install took the
        // first tap (a second tap on a focused field opens the edit menu).
        if !hasKeys(composer, timeout: 5) { composer.tap() }
        print("PASTE: composer \(composer.debugDescription)")
        app.typeText("x")
        XCTAssertTrue(holds(composer, "x", timeout: 5), "the composer takes the keys on a click")
        print("PASTE: focus before \(composer.value(forKey: "hasKeyboardFocus") ?? "?")")

        // From here on the keys go to whatever has them (the app's typeText),
        // as the Mac's do: no click on the composer gives it the keys back.
        UIPasteboard.general.setData(Self.picture(), forPasteboardType: "public.png")
        app.typeKey("v", modifierFlags: .command)
        sleep(2)
        attachScreenshot(app, "pasted")
        print("PASTE: focus after the paste \(composer.value(forKey: "hasKeyboardFocus") ?? "?")")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove Pasted image")).firstMatch.exists, "in the tray")
        app.typeText("a")
        XCTAssertTrue(holds(composer, "xa", timeout: 5), "typed after the paste")

        // Return sends the tray, the words its caption; the upload's row
        // over the composer, then gone once the share is sent.
        app.typeText("\n")
        let upload = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Pasted image")).firstMatch
        print("PASTE: upload row \(upload.waitForExistence(timeout: 10))")
        attachScreenshot(app, "uploading")
        XCTAssertTrue(upload.waitForNonExistence(timeout: 120), "the upload done")
        sleep(2)
        attachScreenshot(app, "uploaded")
        print("PASTE: focus after the upload \(composer.value(forKey: "hasKeyboardFocus") ?? "?")")
        app.typeText("b")
        XCTAssertTrue(holds(composer, "b", timeout: 5), "typed after the upload")

        // A second paste, of words this time, still lands.
        UIPasteboard.general.string = "c"
        app.typeKey("v", modifierFlags: .command)
        // Smart paste puts spaces around a pasted word: "b c".
        XCTAssertTrue(holds(composer, "b c", timeout: 5), "words pasted after the picture")
        attachScreenshot(app, "typed")
    }

    /// A 64-point square of colour, as PNG.
    private static func picture() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
        return renderer.pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
    }

    private func hasKeys(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        return XCTWaiter().wait(for: [expectation(for: focused, evaluatedWith: element)], timeout: timeout) == .completed
    }

    /// The draft holds `text`: around it, what an earlier run left (the caret may sit before it).
    private func holds(_ element: XCUIElement, _ text: String, timeout: TimeInterval) -> Bool {
        // Either case: the on-screen keyboard capitalises the first letter.
        let value = NSPredicate(format: "value CONTAINS[c] %@", text)
        return XCTWaiter().wait(for: [expectation(for: value, evaluatedWith: element)], timeout: timeout) == .completed
    }

    /// The system's questions on a fresh simulator (notifications and the like), allowed.
    private func allowSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "OK", "Allow While Using App"] where springboard.buttons[label].waitForExistence(timeout: 2) {
            springboard.buttons[label].tap()
        }
    }

    private func signIn(_ app: XCUIApplication) {
        let login = app.buttons["I have an account"]
        guard login.waitForExistence(timeout: 20) else { return } // signed in already
        login.tap()
        let jid = app.textFields["signIn.address"]
        XCTAssertTrue(jid.waitForExistence(timeout: 20), "the sign-in form")
        jid.tap()
        jid.typeText("\(user)@another.im")
        app.buttons["signIn.usePassword"].tap()
        let field = app.secureTextFields.firstMatch
        field.tap()
        UIFlow.closeStrongPasswordOffer(app)
        field.typeText(password)
        app.buttons["signIn.password"].tap()
    }
}
