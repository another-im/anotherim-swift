import XCTest

/// An account's pages under Settings: its name and status, Saved messages,
/// the account page (server, console, password, switching off, removal),
/// profile, sessions, gateways, linking a device, the blocked, adding one.
@MainActor
final class AccountSettingsUITests: XCTestCase {
    private let account = "settings.account.me@example.org"

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheAccountsNameIsSaved() {
        let app = launch()
        openSettings(app, account)
        // A double tap takes the one word in: the field sits at the row's end, where a tap puts the cursor before it.
        let name = shown(element(app, "settings.account.name"))
        name.doubleTap()
        name.typeText("Me again")
        tap(button(app, "Save Name"))
        shown(app.staticTexts["Me again"])
    }

    func testTheStatusIsSaved() {
        let app = launch()
        openSettings(app, account)
        replace(element(app, "settings.account.status"), with: "Back on Tuesday")
        tap(button(app, "Save Status"))
        gone(button(app, "Save Status"))
    }

    func testSavedMessagesOpenInChats() {
        let app = launch()
        openSettings(app, account)
        tap(element(app, "settings.account.saved"))
        XCTExpectFailure("Saved messages stays on Settings and takes the tab bar away (the chat opens in the hidden Chats tab)") {
            shown(element(app, "composer.field"))
        }
    }

    func testTheBlockedAreUnblocked() {
        let app = launch()
        openSettings(app, account)
        scrolled(to: element(app, "settings.account.blocked"), in: app).tap()
        shown(text(app, "spam@example.net"))
        tap(button(app, "Unblock"))
        gone(text(app, "spam@example.net"))
        tap(button(app, "Unblock All"))
        confirm(app, "Unblock All")
        gone(text(app, "troll@example.org"))
    }

    func testTheServerAndItsConsole() {
        let app = launch()
        openSettings(app, account)
        tap(element(app, "settings.account.connection"))
        tap(element(app, "settings.account.server"))
        shown(text(app, "ejabberd"))
        scrolled(to: element(app, "settings.server.console"), in: app).tap()
        shown(app.navigationBars["XML Console"])
        shown(text(app, "<presence/>"))
    }

    func testSwitchingTheAccountOff() {
        let app = launch()
        openSettings(app, account)
        tap(element(app, "settings.account.connection"))
        let enabled = shown(element(app, "settings.account.enabled"))
        flip(enabled)
        if app.alerts.firstMatch.waitForExistence(timeout: 2) { answer(app, "Disable Account") }
        expect(enabled, value: "0")
    }

    func testTheWebSocketAddressIsChecked() {
        let app = launch()
        openSettings(app, account)
        tap(element(app, "settings.account.connection"))
        tap(element(app, "settings.account.websocket"))
        let field = shown(app.textFields.firstMatch)
        field.tap()
        field.typeText("example.org")
        shown(text(app, "Enter a ws:// or wss:// address"))
        replace(field, with: "wss://example.org/ws")
        tap(button(app, "Save"))
        shown(element(app, "settings.account.websocket"))
    }

    func testANewPasswordIsTypedTwice() {
        let app = launch()
        openSettings(app, account)
        tap(element(app, "settings.account.connection"))
        tap(element(app, "settings.account.changePassword"))
        let first = shown(app.secureTextFields["New Password"])
        first.tap()
        first.typeText("correct horse")
        let second = app.secureTextFields["Confirm New Password"]
        second.tap()
        second.typeText("correct house")
        shown(text(app, "Passwords do not match."))
        second.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "rse")
        tap(button(app, "Save"))
        shown(element(app, "settings.account.storedPassword"))
    }

    func testRemovingTheWorkAccount() {
        let app = launch()
        openSettings(app, "settings.account.me@work.example.com")
        tap(element(app, "settings.account.connection"))
        scrolled(to: button(app, "Clear Local Message History"), in: app).tap()
        confirm(app, "Clear History")
        scrolled(to: button(app, "Remove Account from This Device"), in: app).tap()
        confirm(app, "Remove")
        // The removed account's pages stay open: back to the list by hand (the tab again pops to its root).
        app.tabBars.buttons["Settings"].tap()
        shown(element(app, account))
        gone(element(app, "settings.account.me@work.example.com"))
    }

    func testTheProfileIsSaved() {
        let app = launch()
        openSettings(app, account)
        scrolled(to: element(app, "settings.account.profile"), in: app).tap()
        let name = shown(app.textFields["Full Name"])
        name.tap()
        name.typeText("Me Myself")
        tap(element(app, "settings.profile.save"))
        expect(name, value: "Me Myself")
    }

    func testSessionsAndALinkForAnotherDevice() {
        let app = launch()
        openSettings(app, account)
        scrolled(to: element(app, "settings.account.sessions"), in: app).tap()
        shown(text(app, "Gajim on Linux"))
        app.navigationBars.buttons.firstMatch.tap()
        scrolled(to: element(app, "settings.account.linkDevice"), in: app).tap()
        shown(text(app, "Sign-in code"))
    }

    func testLinkingAndUnlinkingAGateway() {
        let app = launch()
        openSettings(app, account)
        scrolled(to: element(app, "settings.account.gateways"), in: app).tap()
        tap(text(app, "Telegram"))
        let phone = shown(app.textFields["Phone *"])
        phone.tap()
        phone.typeText("+421900123456")
        tap(element(app, "settings.gateway.link"))
        tap(button(app, "Unlink"))
        confirm(app, "Unlink")
        shown(element(app, "settings.gateway.link"))
    }

    func testAddingAnAccountSignsIn() {
        let app = launch()
        openSettings(app, "settings.addAccount")
        tap(button(app, "Use address and password"))
        replace(element(app, "signIn.address"), with: "new@example.org")
        let password = element(app, "signIn.password")
        password.tap()
        password.typeText("12345")
        tap(element(app, "signIn.continue"))
        gone(element(app, "signIn.continue"), timeout: 10)
    }
}
