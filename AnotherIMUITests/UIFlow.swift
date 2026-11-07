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
