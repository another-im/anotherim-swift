import XCTest

/// The app's type beside its elements, for the eye: on an iPad in landscape
/// (the wide window, the nearest a simulator comes to the Mac) the chat
/// list, a chat with its bubbles, composer and header, the contact's page
/// in the info panel, its OMEMO keys pushed in the panel and back, the keys
/// from the chat header's padlock, and the interface settings with their
/// text size. Screenshots go to TYPE_SHOTS_DIR, named after TYPE_SHOTS_TAG.
/// Runs only with ANOTHERIM_LIVE_TYPE=1, signed in as the account the live
/// scroll test registered (`ScrollEngineLiveUITests`); TYPE_SIZE, when set,
/// is the text size the app is launched with (`-AppTextSize`).
@MainActor
final class TextSizeLiveUITests: XCTestCase {
    private let user = "ztest-scroll-71428"
    private let password = "Zt-scroll-71428-pw"
    private let peer = "ztest-diag-50192"

    override func setUp() async throws {
        continueAfterFailure = true
    }

    func testTypeBesideElements() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["ANOTHERIM_LIVE_TYPE"] == "1", "set ANOTHERIM_LIVE_TYPE=1")
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launchArguments = environment["TYPE_SIZE"].map { ["-AppTextSize", $0] } ?? []
        app.launch()
        try UIFlow.passPinScreen(app)
        signIn(app)

        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", peer))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 120), "the peer's chat in the list")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        sleep(2)
        shot(app, "list")

        rows.firstMatch.tap()
        let identity = app.buttons["chat.header.info"]
        XCTAssertTrue(identity.waitForExistence(timeout: 20), "the chat header")
        sleep(3)
        shot(app, "chat")

        identity.tap()
        sleep(2)
        shot(app, "info")

        let encryption = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Encrypt")).firstMatch
        XCTAssertTrue(encryption.waitForExistence(timeout: 10), "the encryption row")
        encryption.tap()
        sleep(2)
        shot(app, "keys")
        goBack(app)
        sleep(2)
        shot(app, "info-back")

        // The padlock, with the panel shut first: the keys come in it.
        identity.tap()
        sleep(1)
        let lock = app.buttons["chat.header.lock"]
        if lock.waitForExistence(timeout: 5) {
            lock.tap()
            sleep(2)
            shot(app, "lock-keys")
            goBack(app)
            sleep(1)
        }

        openInterfaceSettings(app)
        sleep(2)
        shot(app, "settings-interface")
    }

    /// Back where the page was pushed, else the cross of a sheet.
    private func goBack(_ app: XCUIApplication) {
        for name in ["chevron.left", "Back", "xmark", "Close"] {
            let button = app.buttons[name].firstMatch
            if button.exists, button.isHittable {
                button.tap()
                return
            }
        }
    }

    private func openInterfaceSettings(_ app: XCUIApplication) {
        let settings = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Settings")).firstMatch
        guard settings.waitForExistence(timeout: 5) else { return }
        settings.tap()
        let interface = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Interface")).firstMatch
        if !interface.waitForExistence(timeout: 5) {
            app.swipeUp()
        }
        if interface.waitForExistence(timeout: 5) { interface.tap() }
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
        guard let dir = ProcessInfo.processInfo.environment["TYPE_SHOTS_DIR"] else { return }
        let tag = ProcessInfo.processInfo.environment["TYPE_SHOTS_TAG"].map { "-\($0)" } ?? ""
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(tag).png")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        } catch {
            print("LIVE: shot failed \(error)")
        }
    }
}
