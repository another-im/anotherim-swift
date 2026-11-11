import XCTest

/// The chat header beside the contact page it opens, for the eye: the chat
/// with its header, the page at its top and, at a large type size,
/// scrolled, where the bar takes the contact's picture and name; on an iPad, the page in the wide
/// window's info panel beside the chat (landscape) and laid over it as a
/// drawer (portrait). Screenshots go to MODAL_SHOTS_DIR, named after
/// MODAL_SHOTS_TAG, in the app appearance MODAL_APPEARANCE (light, dark). Runs only with ANOTHERIM_LIVE_MODAL=1, signed in as the
/// account the live scroll test registered (`ScrollEngineLiveUITests`).
@MainActor
final class ModalHeaderLiveUITests: XCTestCase {
    private let user = "ztest-scroll-71428"
    private let password = "Zt-scroll-71428-pw"
    private let peer = "ztest-diag-50192"

    override func setUp() async throws {
        continueAfterFailure = true
    }

    func testChatHeaderAndContactPage() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANOTHERIM_LIVE_MODAL"] == "1", "set ANOTHERIM_LIVE_MODAL=1")
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        // The app's own appearance setting outranks the simulator's.
        let appearance = ProcessInfo.processInfo.environment["MODAL_APPEARANCE"].map { ["-AppAppearance", $0] } ?? []
        app.launchArguments = appearance
        app.launch()
        try UIFlow.passPinScreen(app)
        signIn(app)

        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", peer))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 120), "the peer's chat in the list")
        // The system's notifications prompt, on a fresh simulator.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        rows.firstMatch.tap()
        let identity = app.buttons["chat.header.info"]
        XCTAssertTrue(identity.waitForExistence(timeout: 20), "the chat header")
        sleep(2)
        shot(app, "chat-header")

        identity.tap()
        sleep(2)
        shot(app, isPad ? "info-panel" : "contact-page")

        guard isPad else {
            // At a large type size the page is long enough to scroll its
            // picture and name away, and the bar takes them.
            app.terminate()
            app.launchArguments = appearance + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
            app.launch()
            try UIFlow.passPinScreen(app)
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60))
            rows.firstMatch.tap()
            XCTAssertTrue(identity.waitForExistence(timeout: 20))
            identity.tap()
            sleep(2)
            app.swipeUp(velocity: .slow)
            sleep(2)
            shot(app, "contact-page-scrolled")
            return
        }
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        shot(app, "info-drawer")
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    /// Log in with the account unless it is in already.
    private func signIn(_ app: XCUIApplication) {
        let login = app.buttons["I have an account"]
        guard login.waitForExistence(timeout: 20) else { return }
        login.tap()
        let jid = app.textFields.firstMatch
        XCTAssertTrue(jid.waitForExistence(timeout: 10), "the sign-in form")
        jid.tap()
        jid.typeText("\(user)@another.im")
        app.buttons["signIn.usePassword"].tap()
        let field = app.secureTextFields.firstMatch
        field.tap()
        UIFlow.closeStrongPasswordOffer(app)
        field.typeText(password)
        app.buttons["signIn.password"].tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        attachScreenshot(app, name)
        guard let dir = ProcessInfo.processInfo.environment["MODAL_SHOTS_DIR"] else { return }
        let tag = ProcessInfo.processInfo.environment["MODAL_SHOTS_TAG"].map { "-\($0)" } ?? ""
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(tag).png")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        } catch {
            print("LIVE: shot failed \(error)")
        }
    }
}
