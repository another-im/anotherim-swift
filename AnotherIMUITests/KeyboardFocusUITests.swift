import XCTest

/// Tab and Shift-Tab between a form's fields on a hardware keyboard (an
/// iPad's; a Mac's goes the same way): the registration form's username,
/// password and its confirmation. Needs the network, as the form is
/// another.im's; nothing is sent. A phone has no keyboard focus to move.
@MainActor
final class KeyboardFocusUITests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "keyboard focus moves on an iPad or a Mac")
    }

    func testTabMovesBetweenTheFormsFields() throws {
        let app = try UIFlow.openRegistrationForm()
        let username = app.textFields.firstMatch
        let password = app.secureTextFields.element(boundBy: 0)
        XCTAssertTrue(hasFocus(username), "the username, typed in")
        attachScreenshot(app, "username")

        username.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
        attachScreenshot(app, "after-tab")
        XCTAssertTrue(waitForFocus(password), "Tab: the password")

        password.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: .shift)
        attachScreenshot(app, "after-shift-tab")
        XCTAssertTrue(waitForFocus(username), "Shift-Tab: the username again")
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }

    private func waitForFocus(_ element: XCUIElement, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if hasFocus(element) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return hasFocus(element)
    }
}
