import XCTest

/// The app on fixtures (`FixtureRoot.swift`), in English whatever the
/// simulator's language: the names and texts are `AnotherModelsFixtures`'.
@MainActor
final class ShellUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ screen: String = "shell") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestFixtures", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func testChatsOpenFirst() {
        let app = launch()
        XCTAssertTrue(element(app, "chatlist.chat.alice.smith@example.org").waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Chats"].isSelected)
    }

    func testTabsShowTheirLists() {
        let app = launch()
        app.tabBars.buttons["Contacts"].tap()
        XCTAssertTrue(element(app, "contacts.row.dima@example.org").waitForExistence(timeout: 5))
        app.tabBars.buttons["Calls"].tap()
        XCTAssertTrue(element(app, "calls.list").waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(element(app, "settings.appearance").waitForExistence(timeout: 5))
    }

    func testSendAMessage() {
        let app = launch()
        let chat = element(app, "chatlist.chat.alice.smith@example.org")
        XCTAssertTrue(chat.waitForExistence(timeout: 10))
        chat.tap()
        let field = element(app, "composer.field")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Hello from the UI test")
        XCTAssertEqual(field.value as? String, "Hello from the UI test")
        element(app, "composer.send").tap()
        let bubble = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Hello from the UI test")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 5))
    }

    func testWelcomeOffersBothWays() {
        let app = launch("welcome")
        XCTAssertTrue(element(app, "welcome.signIn").waitForExistence(timeout: 10))
        element(app, "welcome.register").tap()
        XCTAssertTrue(app.navigationBars["Create an account"].waitForExistence(timeout: 5))
    }

    func testLockAsksForThePin() {
        let app = launch("lock")
        XCTAssertTrue(element(app, "lock.pin").waitForExistence(timeout: 10))
    }
}
