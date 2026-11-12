import XCTest

/// Contact info and its OMEMO keys, live (anotherim-js contact-info.ts and
/// encryption-info.ts): the contact's page from the chat header, its lower
/// cards, the Encryption tile's keys and the padlock's. On an iPad in
/// landscape (the wide window) the page stays in the info panel under the
/// keys' modal and is there as it was once the modal is closed; on a phone
/// the keys' sheet takes the place of the contact's (`EncryptionRoute`).
/// Screenshots go to CONTACT_SHOTS_DIR, named after CONTACT_SHOTS_TAG. Runs
/// only with ANOTHERIM_LIVE_CONTACT=1, signed in as the account the live
/// scroll test registered (`ScrollEngineLiveUITests`).
@MainActor
final class ContactInfoLiveUITests: XCTestCase {
    private let user = "ztest-scroll-71428"
    private let password = "Zt-scroll-71428-pw"
    private let peer = "ztest-diag-50192"

    override func setUp() async throws {
        continueAfterFailure = true
    }

    func testContactInfoAndItsKeys() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["ANOTHERIM_LIVE_CONTACT"] == "1", "set ANOTHERIM_LIVE_CONTACT=1")
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launch()
        try UIFlow.passPinScreen(app)
        signIn(app)

        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", peer))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 120), "the peer's chat in the list")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        let name = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", peer)).firstMatch
        let identity = app.buttons["chat.header.info"]
        for _ in 0 ..< 3 where !identity.exists {
            (name.exists ? name : rows.firstMatch).tap()
            _ = identity.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(identity.waitForExistence(timeout: 20), "the chat header")

        identity.tap()
        let tile = app.buttons["contact.tile.encryption"]
        let more = app.buttons["contact.tile.more"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "the Encryption tile")
        sleep(4)
        shot(app, "info")
        app.swipeUp()
        sleep(1)
        shot(app, "info-lower")
        app.swipeDown()
        sleep(1)

        tile.tap()
        let verify = app.buttons["omemo.keys.verify"]
        XCTAssertTrue(verify.waitForExistence(timeout: 10), "the keys' modal")
        sleep(3)
        shot(app, "keys")
        if isPad {
            XCTAssertTrue(more.exists, "the contact's page stays in the panel under the keys")
        } else {
            XCTAssertFalse(more.exists, "the keys' sheet in place of the contact's")
        }
        closeTopmost(app)
        XCTAssertTrue(verify.waitForNonExistence(timeout: 10), "the keys' modal closed")
        sleep(1)
        shot(app, "keys-closed")
        if isPad {
            XCTAssertTrue(more.exists, "the panel as it was")
        }

        // The padlock opens the same modal.
        let lock = app.buttons["chat.header.lock"]
        if lock.waitForExistence(timeout: 5) {
            lock.tap()
            XCTAssertTrue(verify.waitForExistence(timeout: 10), "the padlock's keys")
            sleep(2)
            shot(app, "lock-keys")
            closeTopmost(app)
        }
    }

    /// The cross of the topmost modal: its bar comes after the window's under it.
    private func closeTopmost(_ app: XCUIApplication) {
        for name in ["xmark", "Close"] {
            let buttons = app.buttons.matching(identifier: name).allElementsBoundByIndex
            if let button = buttons.reversed().first(where: { $0.exists && $0.isHittable }) {
                button.tap()
                return
            }
        }
    }

    /// Log in with the account unless it is in already.
    private func signIn(_ app: XCUIApplication) {
        let login = app.buttons["I have an account"]
        guard login.waitForExistence(timeout: 20) else { return }
        login.tap()
        let jid = app.textFields.firstMatch
        XCTAssertTrue(jid.waitForExistence(timeout: 10), "the sign-in form")
        // A fresh simulator can take the first tap before the field is ready for keys.
        for _ in 0 ..< 3 where !app.keyboards.firstMatch.exists {
            jid.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        }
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
        guard let dir = ProcessInfo.processInfo.environment["CONTACT_SHOTS_DIR"] else { return }
        let tag = ProcessInfo.processInfo.environment["CONTACT_SHOTS_TAG"].map { "-\($0)" } ?? ""
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(tag).png")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        } catch {
            print("LIVE: shot failed \(error)")
        }
    }
}
