import XCTest

/// The welcome: signing in with a password (right and wrong), with a link
/// from another device, on a provider of one's own; making an account.
/// The provider's own sign-in page is not opened: it asks the system first.
@MainActor
final class OnboardingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openSignIn(_ app: XCUIApplication) {
        tap(element(app, "welcome.signIn"), timeout: 10)
        tap(button(app, "Use address and password"))
    }

    private func signIn(_ app: XCUIApplication, password: String) {
        replace(element(app, "signIn.address"), with: "me@example.org")
        let field = element(app, "signIn.password")
        field.tap()
        field.typeText(password)
        tap(element(app, "signIn.continue"))
    }

    func testAWrongPasswordIsRefused() {
        let app = launch("welcome")
        openSignIn(app)
        signIn(app, password: "54321")
        shown(text(app, "The server did not accept the username or the password."), timeout: 10)
    }

    func testTheRightPasswordSignsIn() {
        let app = launch("welcome")
        openSignIn(app)
        signIn(app, password: "12345")
        XCTAssertFalse(text(app, "did not accept").waitForExistence(timeout: 3))
        shown(element(app, "signIn.continue"))
    }

    func testAnotherProviderIsChosen() {
        let app = launch("welcome")
        tap(element(app, "welcome.signIn"), timeout: 10)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Provider'")).firstMatch)
        tap(button(app, "Custom server"))
        let server = shown(app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Enter server address'")).firstMatch)
        server.tap()
        server.typeText("example.net")
        shown(text(app, "Your address ends in @example.net."))
        tap(app.navigationBars["Provider"].buttons["Done"])
        shown(text(app, "example.net"))
    }

    func testALinkFromAnotherDeviceSignsIn() {
        let app = launch("welcome")
        tap(element(app, "welcome.signIn"), timeout: 10)
        tap(text(app, "Sign in from another device"))
        let link = shown(app.textFields.matching(NSPredicate(format: "placeholderValue == 'xmpp:…'")).firstMatch)
        link.tap()
        link.typeText("xmpp:me@example.org?login;code=1")
        tap(button(app, "Use"))
        shown(app.navigationBars["Sign in from another device"])
    }

    func testAnAccountIsCreated() {
        let app = launch("welcome")
        tap(element(app, "welcome.register"), timeout: 10)
        let username = shown(app.textFields["Username *"], timeout: 10)
        username.tap()
        username.typeText("newcomer")
        for index in 0 ..< app.secureTextFields.count {
            let field = app.secureTextFields.element(boundBy: index)
            // A tap can go to the keyboard's password suggestions instead: a few tries, then give up.
            var focused = false
            for _ in 0 ..< 3 where !focused {
                field.tap()
                let focus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
                focused = XCTWaiter.wait(for: [focus], timeout: 2) == .completed
            }
            XCTAssertTrue(focused, "The password field takes no typing")
            field.typeText("12345")
        }
        let picture = app.textFields["Enter the text you see *"]
        picture.tap()
        picture.typeText("x7k2p")
        tap(element(app, "register.create"))
        // The form is taken: nothing left to answer, the passwords match.
        XCTAssertFalse(text(app, "Still to answer").waitForExistence(timeout: 3))
        XCTAssertFalse(text(app, "The passwords do not match.").exists)
    }

    func testTheProofOfWorkReplacesThePicture() {
        let app = launch("welcome")
        tap(element(app, "welcome.register"), timeout: 10)
        tap(button(app, "Let the device prove it instead"), timeout: 10)
        tap(button(app, "Read a picture instead"))
        shown(button(app, "Let the device prove it instead"))
    }
}
