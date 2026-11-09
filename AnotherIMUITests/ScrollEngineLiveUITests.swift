import XCTest

/// The chat list with real traffic on the live server, for the eye: the
/// chat opened at its newest row, rows streaming in while it is read at the
/// bottom, older pages loaded above, the jump to the latest row, and the
/// same chat at a large type size. Screenshots go to SCROLL_SHOTS_DIR. Runs
/// only with ANOTHERIM_LIVE_SCROLL=1: it registers (once; later runs sign
/// in) and waits for another account to write, which the shell drives
/// from the `LIVE:` lines it prints.
@MainActor
final class ScrollEngineLiveUITests: XCTestCase {
    private let user = "ztest-scroll-71428"
    private let password = "Zt-scroll-71428-pw"
    private let sender = "ztest-diag-50192"

    override func setUp() async throws {
        continueAfterFailure = true
    }

    func testLiveChat() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANOTHERIM_LIVE_SCROLL"] == "1", "set ANOTHERIM_LIVE_SCROLL=1")
        let app = XCUIApplication()
        app.launch()
        try UIFlow.passPinScreen(app)
        signInOrRegister(app)
        print("LIVE: signed in")

        // The sender's chat, once the whole history is in (its last line is the row's preview).
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", sender))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 180), "the sender's chat in the list")
        let done = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "history 120/120"))
        XCTAssertTrue(done.firstMatch.waitForExistence(timeout: 180), "the history landed")
        shot(app, "chat-list")
        rows.firstMatch.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20) || app.textFields.firstMatch.waitForExistence(timeout: 5), "the composer")
        sleep(2)
        shot(app, "opened-at-newest")
        print("LIVE: chat open")

        // Rows streaming in while read at the bottom.
        let midway = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "live 20/40"))
        XCTAssertTrue(midway.firstMatch.waitForExistence(timeout: 180), "live rows")
        shot(app, "live-streaming")
        let last = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "live 40/40"))
        XCTAssertTrue(last.firstMatch.waitForExistence(timeout: 120), "the last live row")
        sleep(1)
        shot(app, "bottom-stick")

        // Up through the window into the older pages: the chat opened with
        // the newest 50 rows (history 71 on), so a row of the sixties is
        // from a page loaded above.
        let older = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "history 6"))
        for _ in 0 ..< 30 where !older.firstMatch.exists {
            app.swipeDown(velocity: .fast)
            usleep(500_000)
        }
        XCTAssertTrue(older.firstMatch.waitForExistence(timeout: 20), "an older page above the window")
        sleep(1)
        shot(app, "load-older")
        app.swipeDown()
        sleep(1)
        shot(app, "load-older-2")

        // And back down in one go.
        let jump = app.buttons["chat.jumpToLatest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5), "the jump button while away from the end")
        jump.tap()
        sleep(2)
        shot(app, "jump-to-latest")

        // The same chat at a large type size.
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        try UIFlow.passPinScreen(app)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60))
        rows.firstMatch.tap()
        sleep(3)
        shot(app, "large-type")
        app.swipeDown()
        sleep(2)
        shot(app, "large-type-older")
        print("LIVE: done")
    }

    /// Log in with the account, or register it on a fresh server.
    private func signInOrRegister(_ app: XCUIApplication) {
        let login = app.buttons["I have an account"]
        guard login.waitForExistence(timeout: 20) else { return } // signed in already
        if ProcessInfo.processInfo.environment["ANOTHERIM_LIVE_REGISTER"] == "1" {
            app.buttons[UIFlow.createAccount].tap()
            let username = app.textFields.firstMatch
            let deadline = Date().addingTimeInterval(60)
            while !username.exists, Date() < deadline {
                for label in ["Continue", "Next", "Connect"] where app.buttons[label].exists {
                    app.buttons[label].tap()
                    break
                }
                _ = username.waitForExistence(timeout: 3)
            }
            XCTAssertTrue(username.exists, "the registration form")
            username.tap()
            username.typeText(user)
            UIFlow.fillPasswords(app) { field in field.typeText(password) }
            let register = app.buttons["Register"]
            XCTAssertTrue(register.waitForExistence(timeout: 5))
            register.tap()
            let gone = NSPredicate(format: "exists == false")
            XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: register)], timeout: 90), .completed, "registered")
            return
        }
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
        guard let dir = ProcessInfo.processInfo.environment["SCROLL_SHOTS_DIR"] else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
            print("LIVE: shot \(url.path)")
        } catch {
            print("LIVE: shot failed \(error)")
        }
    }
}
