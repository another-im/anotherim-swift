import XCTest

/// The app from a clean install: the PIN is set (twice, as the screen asks),
/// then the welcome screen offers to create an account or sign in. Needs
/// a Debug simulator build, whose presence key is a software one
/// (AppPresenceKey.softwareKeyForTests): a simulator cannot answer the
/// Secure Enclave's `.userPresence`.
@MainActor
final class LaunchUITests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
    }

    func testANewInstallSetsThePinAndShowsWelcome() throws {
        let app = XCUIApplication()
        app.launch()
        attachScreenshot(app, "launch")
        try UIFlow.passPinScreen(app)
        let create = app.buttons[UIFlow.createAccount]
        XCTAssertTrue(create.waitForExistence(timeout: 20), "the welcome screen after the PIN")
        attachScreenshot(app, "welcome")
    }
}
