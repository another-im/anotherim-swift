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
        UIFlow.fillPasswords(app) { field in field.typeText(password) }
        attachScreenshot(app, "registration-filled")
        for index in 0..<2 {
            let value = app.secureTextFields.element(boundBy: index).value as? String ?? ""
            XCTAssertEqual(value.count, password.count, "password field \(index) holds the whole password")
        }

        let register = app.buttons["Register"]
        XCTAssertTrue(register.waitForExistence(timeout: 5))
        // On 2026-11-07 this failed: the keys went in under iOS's strong
        // password card, which kept only the last one in the password field
        // (PasswordFieldUITests); fillPasswords closes the card first.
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
