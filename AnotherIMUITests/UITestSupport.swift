import XCTest

/// The app on fixtures (`FixtureRoot.swift`), in English whatever the
/// simulator's language: the names and texts are `AnotherModelsFixtures'`.
@MainActor
extension XCTestCase {
    /// A fresh app on `screen` (`shell`, `welcome`, `lock`, `setup`), with
    /// more launch arguments after (`-UITestCall audio`, `-UITestPrompt captcha`).
    func launch(_ screen: String = "shell", _ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestFixtures", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + more
        app.launch()
        return app
    }

    func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Anything whose label has these words.
    func text(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// A button by its label, first of its kind.
    func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// A confirmation dialog's button: an action sheet's, or else the last
    /// button so named (the dialog's own, over the one that raised it).
    func confirm(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let inSheet = app.sheets.buttons[label].firstMatch
        if inSheet.waitForExistence(timeout: 2) { return inSheet.tap() }
        let named = app.buttons.matching(NSPredicate(format: "label == %@", label))
        shown(named.firstMatch, file: file, line: line)
        named.element(boundBy: named.count - 1).tap()
    }

    /// An alert's button.
    func answer(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.alerts.buttons[label].firstMatch, file: file, line: line)
    }

    /// A sheet's or a pushed page's way out: the system's Close on iOS 26, else its words.
    func close(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for label in ["Close", "Done", "Cancel"] {
            let button = app.navigationBars.buttons[label].firstMatch
            if button.exists { return button.tap() }
        }
        XCTFail("No way out of \(app.navigationBars.firstMatch)", file: file, line: line)
    }

    /// A button inside a row whose identifier covers the button's own.
    func button(_ app: XCUIApplication, in row: String, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", row, label)).firstMatch
    }

    /// A menu picker's button: its label, then what it holds.
    func picker(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    /// The element, once it is there; the test stops when it never comes.
    @discardableResult
    func shown(_ element: XCUIElement, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            // What there was instead, in the log.
            print(XCUIApplication().debugDescription)
            XCTFail("Not shown: \(element)", file: file, line: line)
        }
        return element
    }

    func tap(_ element: XCUIElement, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        shown(element, timeout: timeout, file: file, line: line).tap()
    }

    func gone(_ element: XCUIElement, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: timeout), "Still shown: \(element)", file: file, line: line)
    }

    /// Waits for the element's value: a switch's "1" or "0", a field's words.
    func expect(_ element: XCUIElement, value: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, "\(element) is not \(value)", file: file, line: line)
    }

    /// Types into a field after taking out what it held.
    func replace(_ field: XCUIElement, with words: String, file: StaticString = #filePath, line: UInt = #line) {
        // At its far end, so the cursor is after the text whichever side it sits on.
        shown(field, file: file, line: line).coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        // An empty field's value is its placeholder: deleting that much more does no harm.
        let old = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + words)
    }

    /// A switch's own knob: a tap on a form row's middle can miss it.
    func flip(_ toggle: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let knob = shown(toggle, file: file, line: line).switches.firstMatch
        (knob.exists ? knob : toggle).tap()
    }

    /// The element, scrolling up to it: a list makes its rows as they come into view.
    @discardableResult
    func scrolled(to element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        var swipes = 0
        while !((element.exists || element.waitForExistence(timeout: 1)) && element.isHittable), swipes < 10 {
            app.swipeUp(velocity: .slow)
            swipes += 1
        }
        return shown(element, timeout: 1, file: file, line: line)
    }

    /// A chat from the Chats tab, by address.
    func openChat(_ app: XCUIApplication, _ jid: String, file: StaticString = #filePath, line: UInt = #line) {
        shown(element(app, "chatlist.compose"), timeout: 10, file: file, line: line)
        scrolled(to: element(app, "chatlist.chat.\(jid)"), in: app, file: file, line: line).tap()
        shown(element(app, "composer.field"), file: file, line: line)
    }

    /// The chat's info, from its header; a phone's 1:1 chat shows no header
    /// (its calls, lock and search take the bar), so there the lock's keys
    /// open, pushed over the info, and Back leaves the info.
    func openDetails(_ app: XCUIApplication, _ jid: String, file: StaticString = #filePath, line: UInt = #line) {
        openChat(app, jid, file: file, line: line)
        let header = element(app, "conversation.header")
        if header.exists { return header.tap() }
        tap(element(app, "conversation.lock"), file: file, line: line)
        let keys = shown(app.navigationBars["Encryption"], file: file, line: line)
        keys.buttons.firstMatch.tap()
        gone(keys, file: file, line: line)
    }

    /// A message bubble by its words.
    func bubble(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        text(app, words)
    }

    /// A Settings tab's row.
    func openSettings(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.tabBars.buttons["Settings"], timeout: 10, file: file, line: line)
        tap(element(app, identifier), file: file, line: line)
    }
}
