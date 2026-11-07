import XCTest

/// A new account on another.im through the registration screen, as a person
/// makes one: the PIN, "Create an account", the server's form, the username
/// and the password twice, "Register", and the app past it. Skipped unless
/// ANOTHERIM_LIVE_REGISTRATION=1 (`ANOTHERIM_LIVE_REGISTRATION=1 make
/// ui-test`): the server lets one IP register once per 600 s, and every run
/// leaves an account behind, named ztest-ui<random> with the password
/// printed to the log.
@MainActor
final class LiveRegistrationUITests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
    }

    func testRegisteringANewAccount() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["ANOTHERIM_LIVE_REGISTRATION"] == "1",
            "registers on the live server: set ANOTHERIM_LIVE_REGISTRATION=1"
        )
        let app = XCUIApplication()
        app.launch()
        try UIFlow.passPinScreen(app)
        let create = app.buttons[UIFlow.createAccount]
        XCTAssertTrue(create.waitForExistence(timeout: 20), "the welcome screen after the PIN")
        create.tap()

        // The server's form: the screen may ask to go on first (the server
        // picker), then fetches the form; the username field is its sign.
        let username = app.textFields.firstMatch
        let deadline = Date().addingTimeInterval(60)
        while !username.exists, Date() < deadline {
            for label in ["Continue", "Next", "Connect"] where app.buttons[label].exists {
                app.buttons[label].tap()
                break
            }
            _ = username.waitForExistence(timeout: 3)
        }
        attachScreenshot(app, "registration-form")
        XCTAssertTrue(username.exists, "the registration form")

        let user = "ztest-ui\(Int.random(in: 10_000...99_999))"
        let password = "Zt-ui-\(user)-pw"
        print("LiveRegistrationUITests: \(user)@another.im / \(password)")
        username.tap()
        username.typeText(user)
        let secure = app.secureTextFields
        XCTAssertGreaterThanOrEqual(secure.count, 2, "the password and its confirmation")
        // Typed into the app once the field has the keyboard.
        for index in 0..<2 {
            secure.element(boundBy: index).tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
            sleep(1)
            app.typeText(password)
        }
        attachScreenshot(app, "registration-filled")

        let register = app.buttons["Register"]
        XCTAssertTrue(register.waitForExistence(timeout: 5))
        // On 2026-11-07 this failed: the password field kept only the last
        // character typed (the confirmation kept them all), so the two did
        // not match and Register stayed disabled.
        XCTAssertTrue(register.isEnabled, "a filled form can be sent")
        register.tap()

        // Registered and signed in: the registration screen goes, with no
        // error alert in its place.
        let gone = NSPredicate(format: "exists == false")
        let wait = expectation(for: gone, evaluatedWith: register)
        XCTAssertEqual(XCTWaiter().wait(for: [wait], timeout: 90), .completed, "the app past registration")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no error")
        attachScreenshot(app, "registered")
    }
}
