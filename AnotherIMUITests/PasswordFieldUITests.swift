import XCTest

/// The registration form's password fields keep every character, however a
/// person puts them in: key by key, typed in one go, pasted, or iOS's own
/// strong password. Fills the form on another.im but never presses
/// Register, so no account is made.
///
/// On 2026-11-07 the password field kept only the last character typed:
/// the keys went in while iOS's "Use Strong Password?" card was up, and
/// AutoFill then replaces each password field's whole text with every key.
/// The tests close the card first, as a person on the on-screen keyboard
/// must; `testStrongPasswordFillsBothFields` takes the offer instead.
@MainActor
final class PasswordFieldUITests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
    }

    /// Key by key on the on-screen keyboard, as a thumb types.
    func testKeyByKeyPasswordIsKept() throws {
        let app = try UIFlow.openRegistrationForm()
        let password = "qwertyzxcv"
        UIFlow.fillPasswords(app) { _ in
            for character in password {
                let key = app.keys[String(character)]
                XCTAssertTrue(key.waitForExistence(timeout: 5), "the key \(character)")
                key.tap()
            }
        }
        try assertPasswords(app, password, "keys")
    }

    /// The whole password typed in one go (XCUITest's typeText: a hardware
    /// keyboard's keys).
    func testTypedPasswordIsKeptWhole() throws {
        let app = try UIFlow.openRegistrationForm()
        let password = "Zt-ui-whole-82kq-pw"
        UIFlow.fillPasswords(app) { field in field.typeText(password) }
        try assertPasswords(app, password, "typed")
    }

    /// Pasted from the edit menu.
    func testPastedPasswordIsKept() throws {
        let app = try UIFlow.openRegistrationForm()
        let password = "Zt-ui-paste-71mz-pw"
        UIPasteboard.general.string = password
        UIFlow.fillPasswords(app) { field in
            field.press(forDuration: 1.2)
            let paste = app.menuItems["Paste"]
            XCTAssertTrue(paste.waitForExistence(timeout: 5), "the edit menu's Paste")
            paste.tap()
        }
        try assertPasswords(app, password, "pasted")
    }

    /// iOS's offer taken: its strong password lands in both fields alike.
    func testStrongPasswordFillsBothFields() throws {
        let app = try UIFlow.openRegistrationForm()
        let secure = app.secureTextFields
        secure.element(boundBy: 0).tap()
        let offer = UIFlow.strongPasswordOffer(app)
        try XCTSkipUnless(offer.waitForExistence(timeout: 5), "iOS made no strong-password offer here")
        offer.tap()
        // Some iOS versions confirm the choice once more.
        for label in ["Use Strong Password", "Use"] where app.buttons[label].waitForExistence(timeout: 2) {
            app.buttons[label].tap()
            break
        }
        attachScreenshot(app, "strong-filled")
        let first = secure.element(boundBy: 0).value as? String ?? ""
        let second = secure.element(boundBy: 1).value as? String ?? ""
        // A simulator without Passwords set up offers but fills nothing.
        try XCTSkipIf(first.isEmpty && second.isEmpty, "iOS filled no strong password here")
        XCTAssertGreaterThan(first.count, 8, "a strong password in the password field")
        XCTAssertEqual(first.count, second.count, "the same password in the confirmation")
        XCTAssertFalse(app.staticTexts["Passwords do not match"].exists, "the passwords match")
        XCTAssertTrue(app.buttons["Register"].isEnabled, "a filled form can be sent")
    }

    /// The sign-in screen's one password field (textContentType .password,
    /// so no strong-password offer) keeps what is typed.
    func testLoginPasswordIsKept() throws {
        let app = XCUIApplication()
        app.launch()
        try UIFlow.passPinScreen(app)
        let login = app.buttons["I have an account"]
        XCTAssertTrue(login.waitForExistence(timeout: 20), "the welcome screen after the PIN")
        login.tap()
        let jid = app.textFields.firstMatch
        XCTAssertTrue(jid.waitForExistence(timeout: 10), "the sign-in form")
        attachScreenshot(app, "login")
        jid.tap()
        jid.typeText("ztest-ui@another.im")
        // The provider's page is the default; the password is a tap away.
        app.buttons["signIn.usePassword"].tap()
        let password = "Zt-ui-login-55rt-pw"
        let field = app.secureTextFields.firstMatch
        field.tap()
        UIFlow.closeStrongPasswordOffer(app)
        field.typeText(password)
        attachScreenshot(app, "login-filled")
        XCTAssertEqual((field.value as? String ?? "").count, password.count, "the password field holds the whole password")
    }

    /// Both fields hold the whole password: as many dots as characters, no
    /// mismatch, Register enabled; shown (the eye), the text is the password.
    private func assertPasswords(_ app: XCUIApplication, _ password: String, _ name: String) throws {
        attachScreenshot(app, "\(name)-filled")
        let secure = app.secureTextFields
        for index in 0..<2 {
            let value = secure.element(boundBy: index).value as? String ?? ""
            XCTAssertEqual(value.count, password.count, "field \(index) holds \(value.count) of \(password.count) characters")
        }
        XCTAssertFalse(app.staticTexts["Passwords do not match"].exists, "the passwords match")
        XCTAssertTrue(app.buttons["Register"].isEnabled, "a filled form can be sent")
        app.buttons.matching(identifier: "eye.slash.fill").firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "eye").firstMatch.waitForExistence(timeout: 3), "the password shown")
        let shown = app.textFields.matching(NSPredicate(format: "value == %@", password))
        XCTAssertTrue(shown.firstMatch.waitForExistence(timeout: 3), "the shown password reads back whole")
        attachScreenshot(app, "\(name)-shown")
    }
}
