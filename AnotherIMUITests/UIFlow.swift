import XCTest

/// The steps the UI tests share.
@MainActor
enum UIFlow {
    /// The PIN the tests set; any six digits do.
    static let pin = "482915"
    static let createAccount = "Create an account"

    /// Set the PIN on a fresh install (entered and confirmed), or enter it
    /// on a later launch. Does nothing when no PIN screen comes up.
    static func passPinScreen(_ app: XCUIApplication, pin: String = pin) throws {
        answerNotificationsQuestion()
        let first = app.buttons[String(pin.prefix(1))]
        guard first.waitForExistence(timeout: 20) else { return }
        // A new PIN is asked for twice; an existing one once, after which
        // the keypad is gone.
        for _ in 0..<2 {
            guard app.buttons[String(pin.prefix(1))].waitForExistence(timeout: 5) else { return }
            for digit in pin {
                app.buttons[String(digit)].tap()
            }
            // The screen moves on (confirm, or unlock) after the last digit.
            _ = app.buttons[createAccount].waitForExistence(timeout: 3)
            if app.buttons[createAccount].exists { return }
        }
    }

    /// A new install asks to send notifications over the PIN screen; the
    /// tests answer no, as nothing in them needs one.
    static func answerNotificationsQuestion() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let refuse = springboard.alerts.buttons["Don’t Allow"]
        if refuse.waitForExistence(timeout: 5) {
            refuse.tap()
        }
    }

    /// A fresh launch through the PIN to another.im's registration form
    /// (so this needs the network), the username typed in. Nothing is sent.
    static func openRegistrationForm(file: StaticString = #filePath, line: UInt = #line) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        try passPinScreen(app)
        let create = app.buttons[createAccount]
        XCTAssertTrue(create.waitForExistence(timeout: 20), "the welcome screen after the PIN", file: file, line: line)
        create.tap()
        // The screen may ask to go on first (the server picker), then
        // fetches the form; the username field is its sign.
        let username = app.textFields.firstMatch
        let deadline = Date().addingTimeInterval(60)
        while !username.exists, Date() < deadline {
            for label in ["Continue", "Next", "Connect"] where app.buttons[label].exists {
                app.buttons[label].tap()
                break
            }
            _ = username.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(username.exists, "the registration form", file: file, line: line)
        username.tap()
        username.typeText("ztest-ui\(Int.random(in: 10_000...99_999))")
        return app
    }

    /// Fill the password and its confirmation: each field tapped, iOS's
    /// strong-password offer closed, then `enter` puts the text in.
    static func fillPasswords(_ app: XCUIApplication, enter: (XCUIElement) -> Void) {
        let secure = app.secureTextFields
        XCTAssertGreaterThanOrEqual(secure.count, 2, "the password and its confirmation")
        for index in 0..<2 {
            let field = secure.element(boundBy: index)
            field.tap()
            closeStrongPasswordOffer(app)
            enter(field)
        }
    }

    /// The "Use Strong Password?" card iOS puts where the keyboard goes
    /// when a new-password field (textContentType .newPassword, beside a
    /// username) takes focus.
    static func strongPasswordOffer(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["GenerateStrongPasswordButton"]
    }

    /// Close the strong-password offer, as a person choosing their own
    /// password does, and wait for the keyboard. While the card is up a
    /// typed key (a hardware keyboard's, or XCUITest's typeText) goes
    /// through AutoFill, which replaces the whole text of every password
    /// field with it: the field keeps only the last character, and the
    /// other password field gets it too.
    static func closeStrongPasswordOffer(_ app: XCUIApplication) {
        guard strongPasswordOffer(app).waitForExistence(timeout: 3) else { return }
        let close = app.buttons.matching(identifier: "xmark").firstMatch
        if close.exists {
            close.tap()
        } else if app.buttons["Choose My Own Password"].exists {
            app.buttons["Choose My Own Password"].tap()
        }
        XCTAssertTrue(app.keys.firstMatch.waitForExistence(timeout: 5), "the keyboard after the offer")
    }
}

extension XCTestCase {
    /// A screenshot kept in the result bundle (xcresult), named `name`.
    @MainActor
    func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
