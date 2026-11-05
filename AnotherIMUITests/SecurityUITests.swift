import XCTest

/// Encryption keys: a chat's devices (trust, a changed key, comparing codes,
/// resetting), a room's, the account's own, and the certificate and
/// CAPTCHA questions the shell asks over everything.
@MainActor
final class SecurityUITests: XCTestCase {
    private let alice = "alice.smith@example.org"
    /// The code Alice's laptop (device 201) shares: `Fixtures.fingerprint(12)`.
    private let laptopCode = "xmpp:alice.smith@example.org?omemo-sid-201=6a99b44c08d12dfda708a7ae4540215fe3779b1081af14c11fe68e72be1e0823"

    override func setUp() {
        continueAfterFailure = false
    }

    private func openKeys(_ app: XCUIApplication) {
        openChat(app, alice)
        tap(element(app, "conversation.lock"))
        shown(app.navigationBars["Encryption"])
    }

    func testTheLockOpensTheChatsKeys() {
        let app = launch()
        openKeys(app)
        shown(element(app, "security.device.101"))
        shown(element(app, "security.device.201"))
        scrolled(to: element(app, "security.ownDevice"), in: app)
    }

    func testALaptopIsTrusted() {
        let app = launch()
        openKeys(app)
        tap(element(app, "security.device.201"))
        tap(button(app, in: "security.trust.201", "Trust"))
        // The page follows the trust that comes back.
        shown(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '#201' AND NOT (label CONTAINS 'Undecided')")).firstMatch)
        app.navigationBars.buttons["BackButton"].tap()
        shown(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'security.device.201' AND NOT (label CONTAINS 'Undecided')")).firstMatch)
    }

    func testAChangedKeyIsAccepted() {
        let app = launch()
        openKeys(app)
        tap(element(app, "security.accept.301"))
        answer(app, "Accept new key")
        gone(element(app, "security.accept.301"))
    }

    func testComparingCodesVerifiesTheLaptop() {
        let app = launch()
        openKeys(app)
        scrolled(to: element(app, "security.compare"), in: app).tap()
        shown(element(app, "security.ownCode"))
        let code = scrolled(to: element(app, "security.code"), in: app)
        code.tap()
        code.typeText(laptopCode)
        tap(element(app, "security.verify"))
        shown(text(app, "verified"))
    }

    func testSomeoneElsesCodeIsRefused() {
        let app = launch()
        openKeys(app)
        scrolled(to: element(app, "security.compare"), in: app).tap()
        let code = scrolled(to: element(app, "security.code"), in: app)
        code.tap()
        code.typeText("xmpp:bob@example.org?omemo-sid-1=00")
        tap(element(app, "security.verify"))
        shown(text(app, "That code belongs to someone else."))
    }

    func testResettingSessionsAsksFirst() {
        let app = launch()
        openKeys(app)
        scrolled(to: element(app, "security.reset"), in: app).tap()
        confirm(app, "Reset Sessions")
        shown(element(app, "security.reset"))
    }

    func testTurningEncryptionOffAsksFirst() {
        let app = launch()
        openKeys(app)
        let encrypt = shown(element(app, "security.encrypt"))
        flip(encrypt)
        answer(app, "Turn Off")
        expect(encrypt, value: "0")
    }

    func testARoomsKeysTakeAVersion() {
        let app = launch()
        openDetails(app, "hiking.club@conference.example.org")
        scrolled(to: element(app, "details.security"), in: app).tap()
        shown(text(app, "carol@example.net"))
        tap(element(app, "security.mode"))
        tap(button(app, "OMEMO 2 only"))
        shown(text(app, "OMEMO 2 only"))
    }

    func testTheAccountsDeviceIsRenamed() {
        let app = launch()
        openSettings(app, "settings.account.me@example.org")
        tap(element(app, "settings.account.security"))
        // The row's identifier covers its Rename's (`security.rename`).
        tap(button(app, "Rename"))
        replace(app.alerts.textFields.firstMatch, with: "Work phone")
        answer(app, "Save")
        shown(text(app, "Work phone"))
    }

    func testBlindTrustAsksFirst() {
        let app = launch()
        openSettings(app, "settings.account.me@example.org")
        tap(element(app, "settings.account.security"))
        let blind = shown(element(app, "security.blindTrust"))
        flip(blind)
        answer(app, "Trust Automatically")
        expect(blind, value: "1")
    }

    func testInactiveDevicesAreCleared() {
        let app = launch()
        openSettings(app, "settings.account.me@example.org")
        tap(element(app, "settings.account.security"))
        scrolled(to: element(app, "security.clearInactive"), in: app).tap()
        confirm(app, "Clear Inactive Devices")
        gone(element(app, "security.clearInactive"))
    }

    func testAnUntrustedCertificateIsTrusted() {
        let app = launch("shell", ["-UITestPrompt", "certificate"])
        tap(element(app, "security.certificate.trust"), timeout: 10)
        gone(element(app, "security.certificate.trust"))
        shown(element(app, "chatlist.chat.\(alice)"))
    }

    func testAnUntrustedCertificateIsLeftAlone() {
        let app = launch("shell", ["-UITestPrompt", "certificate"])
        tap(element(app, "security.certificate.cancel"), timeout: 10)
        gone(element(app, "security.certificate.cancel"))
    }

    func testACaptchaIsAnswered() {
        let app = launch("shell", ["-UITestPrompt", "captcha"])
        shown(element(app, "captcha.send"), timeout: 10)
        let answerField = app.textFields["Enter the text you see *"]
        tap(answerField)
        answerField.typeText("x7k2p")
        tap(element(app, "captcha.send"))
        gone(element(app, "captcha.send"))
    }

    func testACaptchaIsPutAside() {
        let app = launch("shell", ["-UITestPrompt", "captcha"])
        tap(element(app, "captcha.cancel"), timeout: 10)
        gone(element(app, "captcha.cancel"))
    }
}
