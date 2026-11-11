import XCTest

/// The message menu's reaction row and the picker behind its "+", on the
/// live server, for the eye: the account and the chat of
/// ScrollEngineLiveUITests (run that once first, it registers the account
/// and fills the chat). A long press on a row, the menu with the quick six
/// in one row, "+" to the picker, a search, a pick (a real reaction, on the
/// test accounts), and the picker again with the pick on its clock tab.
/// Screenshots go to the result bundle and REACTION_SHOTS_DIR. Runs only
/// with ANOTHERIM_LIVE_REACTIONS=1.
@MainActor
final class ReactionMenuLiveUITests: XCTestCase {
    private let user = "ztest-scroll-71428"
    private let password = "Zt-scroll-71428-pw"
    private let sender = "ztest-diag-50192"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testMenuRowAndPicker() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANOTHERIM_LIVE_REACTIONS"] == "1", "set ANOTHERIM_LIVE_REACTIONS=1")
        let app = XCUIApplication()
        app.launch()
        try UIFlow.passPinScreen(app)
        signIn(app)

        let chat = app.staticTexts[sender]
        XCTAssertTrue(chat.waitForExistence(timeout: 180), "the sender's chat in the list")
        chat.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20) || app.textFields.firstMatch.waitForExistence(timeout: 5), "the composer")
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "live ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "a row of the chat")
        sleep(1)

        row.press(forDuration: 1.0)
        sleep(2)
        shot(app, "menu")
        let more = app.buttons["Add reaction"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "the menu's +")
        more.tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the picker's search")
        sleep(1)
        shot(app, "picker")
        search.tap()
        search.typeText("cat")
        sleep(1)
        shot(app, "picker-search")
        let cat = app.buttons["cat face"]
        XCTAssertTrue(cat.waitForExistence(timeout: 5), "the cat among the matches")
        cat.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "the picker closed on the pick")
        sleep(2)
        shot(app, "reacted")

        row.press(forDuration: 1.0)
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.buttons["Recently used"].waitForExistence(timeout: 10), "the clock tab")
        sleep(1)
        shot(app, "picker-recent")
        // Take the cat back from the clock tab, as a quick one is.
        app.buttons["cat face"].tap()
        sleep(2)
        shot(app, "taken-back")
    }

    private func signIn(_ app: XCUIApplication) {
        let login = app.buttons["I have an account"]
        guard login.waitForExistence(timeout: 20) else { return } // signed in already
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
        guard let dir = ProcessInfo.processInfo.environment["REACTION_SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
