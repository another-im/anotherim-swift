import XCTest

/// The lock screen with a PIN (`Fixtures.pin`): a wrong one is refused, the
/// right one opens the app; Forgot PIN asks first. The first setup's
/// Continue. The misses are not counted across launches (`-app_lock_failures`).
@MainActor
final class LockUITests: XCTestCase {
    private let noMisses = ["-app_lock_failures", "0", "-app_lock_retry_at", "0"]

    override func setUp() {
        continueAfterFailure = false
    }

    private func typePin(_ app: XCUIApplication, _ pin: String) {
        let field = shown(element(app, "lock.pin"), timeout: 10)
        field.tap()
        field.typeText(pin)
    }

    func testAWrongPinIsRefused() {
        let app = launch("lock", noMisses)
        typePin(app, "000000")
        shown(text(app, "Wrong PIN."))
        shown(element(app, "lock.pin"))
    }

    func testTheRightPinOpensTheApp() {
        let app = launch("lock", noMisses)
        typePin(app, "135790")
        shown(element(app, "chatlist.chat.alice.smith@example.org"), timeout: 10)
        gone(element(app, "lock.pin"))
    }

    func testForgottenPinAsksBeforeDeletingEverything() {
        let app = launch("lock", noMisses)
        tap(element(app, "lock.forgot"), timeout: 10)
        confirm(app, "Delete everything on this device")
        shown(element(app, "lock.pin"))
    }

    func testTheFirstSetupContinues() {
        let app = launch("setup")
        tap(element(app, "lock.unlock"), timeout: 10)
        shown(text(app, "Protect your messages"))
    }
}
