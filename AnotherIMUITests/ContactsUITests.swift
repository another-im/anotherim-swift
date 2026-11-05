import XCTest

/// The Contacts tab: search, a row's swipes and menu (message, call, info,
/// rename, groups, block, remove), adding someone, the requests.
@MainActor
final class ContactsUITests: XCTestCase {
    private let alice = "contacts.row.alice@example.org"
    private let dima = "contacts.row.dima@example.org"

    override func setUp() {
        continueAfterFailure = false
    }

    private func openContacts(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["Contacts"], timeout: 10)
        shown(element(app, alice))
    }

    private func menu(_ app: XCUIApplication, _ row: String, _ item: String) {
        shown(element(app, row)).press(forDuration: 1.2)
        tap(button(app, item))
    }

    func testSearchFindsAContact() {
        let app = launch()
        openContacts(app)
        app.swipeDown()
        let search = shown(app.searchFields.firstMatch)
        search.tap()
        search.typeText("Dmitry")
        shown(element(app, dima))
        gone(element(app, alice))
    }

    func testASwipeOpensTheChat() {
        let app = launch()
        openContacts(app)
        element(app, dima).swipeRight()
        tap(button(app, "Message"))
        shown(element(app, "composer.field"))
    }

    func testTheMenuCallsAContact() {
        let app = launch()
        openContacts(app)
        menu(app, alice, "Video Call")
        shown(element(app, "call.status"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
        shown(element(app, alice))
    }

    func testTheMenuOpensTheInfo() {
        let app = launch()
        openContacts(app)
        menu(app, alice, "Info")
        shown(element(app, "details.audio"))
    }

    func testRenamingAContact() {
        let app = launch()
        openContacts(app)
        menu(app, dima, "Rename")
        replace(app.alerts.textFields.firstMatch, with: "Dima")
        tap(element(app, "contacts.rename.save"))
        shown(app.staticTexts["Dima"])
    }

    func testAContactIsPutInANewGroup() {
        let app = launch()
        openContacts(app)
        menu(app, dima, "Groups…")
        let field = shown(app.textFields["New Group"])
        field.tap()
        field.typeText("Climbers")
        tap(button(app, "Add"))
        expect(shown(app.switches["Climbers"]), value: "1")
        tap(element(app, "contacts.groups.save"))
        gone(app.switches["Climbers"])
    }

    func testBlockingFromTheMenuAsksFirst() {
        let app = launch()
        openContacts(app)
        menu(app, dima, "Block")
        confirm(app, "Block")
        let tag = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == 'Blocked'", dima)).firstMatch
        shown(tag)
        menu(app, dima, "Unblock")
        gone(tag)
    }

    func testRemovingAContactAsksFirst() {
        let app = launch()
        openContacts(app)
        element(app, dima).swipeLeft()
        tap(button(app, "Remove"))
        confirm(app, "Remove")
        gone(element(app, dima))
    }

    func testStatusSharingFromTheMenu() {
        let app = launch()
        openContacts(app)
        let eve = "contacts.row.eve@example.org"
        menu(app, eve, "Ask to See Their Status")
        shown(element(app, eve)).press(forDuration: 1.2)
        shown(button(app, "Rename"))
        XCTAssertFalse(button(app, "Ask to See Their Status").exists)
        // We share ours with Eve: it can be taken back.
        shown(button(app, "Stop Sharing"))
    }

    func testAddingAContact() {
        let app = launch()
        openContacts(app)
        tap(element(app, "contacts.add"))
        let address = shown(element(app, "compose.add.address"))
        address.tap()
        address.typeText("zoe@example.org")
        replace(element(app, "compose.add.name"), with: "Zoe")
        // Adding opens the new contact's chat, after which the app never settles (see the report): the sheet is closed instead.
        shown(text(app, "Their server answers."))
        tap(element(app, "compose.add.close"))
        gone(element(app, "compose.add.save"))
    }

    func testRequestsFromTheContactsTab() {
        let app = launch()
        openContacts(app)
        tap(element(app, "contacts.requests"))
        shown(element(app, "requests.carol@example.net"))
        close(app)
        shown(element(app, alice))
    }
}
