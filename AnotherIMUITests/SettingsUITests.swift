import XCTest

/// The Settings tab's own pages: privacy, security and the PIN, appearance,
/// data and the backup's passphrase, about.
@MainActor
final class SettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testPrivacySwitchesSwitch() {
        let app = launch()
        openSettings(app, "settings.privacy")
        let typing = shown(app.switches["Typing Status"])
        expect(typing, value: "1")
        flip(typing)
        expect(typing, value: "0")
        let strangers = shown(app.switches["Messages"])
        flip(strangers)
        expect(strangers, value: "1")
        tap(element(app, "settings.privacy.linkPreviews"))
        tap(button(app, "None"))
        shown(text(app, "None"))
    }

    func testAppearanceGoesDarkAndBack() {
        let app = launch()
        openSettings(app, "settings.appearance")
        tap(button(app, "Dark"))
        shown(text(app, "Accent Color"))
        tap(button(app, "System"))
        let keyboard = shown(app.switches["Keyboard When a Chat Opens"])
        flip(keyboard)
        expect(keyboard, value: "1")
        flip(keyboard)
        expect(keyboard, value: "0")
    }

    func testTheBackupWantsTwoMatchingPassphrases() {
        let app = launch()
        openSettings(app, "settings.data")
        flip(shown(app.switches["Auto-download"]))
        tap(element(app, "settings.backup"))
        let passphrase = shown(app.secureTextFields["Passphrase"])
        passphrase.tap()
        passphrase.typeText("short")
        shown(text(app, "At least 8 characters."))
        let again = app.secureTextFields["Passphrase Again"]
        again.tap()
        again.typeText("different one")
        shown(text(app, "The two do not match."))
        XCTAssertFalse(element(app, "settings.backup.make").isEnabled)
    }

    func testANewPinIsTypedTwice() {
        let app = launch()
        openSettings(app, "settings.security")
        flip(element(app, "settings.pin"))
        let field = shown(element(app, "lock.pin"))
        shown(text(app, "New PIN"))
        field.tap()
        field.typeText("135790")
        shown(text(app, "Repeat the PIN"))
        element(app, "lock.pin").typeText("135790")
        gone(element(app, "lock.pin"))
        shown(element(app, "settings.lockNow"))
    }

    func testDifferentPinsStartOver() {
        let app = launch()
        openSettings(app, "settings.security")
        flip(element(app, "settings.pin"))
        let field = shown(element(app, "lock.pin"))
        field.tap()
        field.typeText("135790")
        shown(text(app, "Repeat the PIN"))
        element(app, "lock.pin").typeText("246801")
        shown(text(app, "The PINs did not match."))
        close(app)
        gone(element(app, "lock.pin"))
    }

    func testTheLockWaitsLonger() {
        let app = launch()
        openSettings(app, "settings.security")
        tap(picker(app, "Lock Again After"))
        tap(button(app, "1 minute"))
        shown(text(app, "1 minute"))
        tap(element(app, "settings.lockNow"))
    }

    func testAnAppCertificateIsRemoved() {
        let app = launch()
        openSettings(app, "settings.security")
        let entry = scrolled(to: element(app, "security.certificate.sso.example.net"), in: app)
        entry.swipeLeft()
        tap(button(app, "Remove"))
        confirm(app, "Remove")
        gone(element(app, "security.certificate.sso.example.net"))
    }

    func testAboutShowsTheVersions() {
        let app = launch()
        openSettings(app, "settings.about")
        shown(text(app, "libtacky v1.1.6"))
        shown(text(app, "feat/ui-redesign"))
    }
}
