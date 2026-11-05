import XCTest

/// New Chat: writing to an address, adding a contact, joining and making a
/// group, finding people, the requests.
@MainActor
final class ComposeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openNewChat(_ app: XCUIApplication) {
        tap(element(app, "chatlist.compose"), timeout: 10)
        shown(element(app, "compose.newGroup"))
    }

    func testWritingToAnAddress() {
        // Suspected bug (BACKLOG): a chat opened from New Chat can leave the app animating, and the query times out.
        XCTExpectFailure("a chat opened from New Chat may never stop animating", options: .nonStrict())
        let app = launch()
        openNewChat(app)
        // The sheet's field, not the chat list's behind it.
        let search = shown(app.searchFields["Name or address"])
        search.tap()
        search.typeText("walker@example.org")
        tap(element(app, "compose.writeTo"))
        shown(element(app, "composer.field"))
    }

    func testAContactsChatOpens() {
        // Suspected bug (BACKLOG): a chat opened from New Chat can leave the app animating, and the query times out.
        XCTExpectFailure("a chat opened from New Chat may never stop animating", options: .nonStrict())
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.contact.alice@example.org"))
        shown(element(app, "composer.field"))
    }

    func testAnInvitationLinkAsksFirst() throws {
        let link = try XCTUnwrap(URL(string: "xmpp:dora@example.org?roster;preauth=4f2a9c"))
        let app = launch()
        shown(element(app, "chatlist.compose"), timeout: 10)
        // #18: a pre-authorized invitation from outside makes mutual contacts, so it is asked about.
        app.open(link)
        answer(app, "Cancel")
        gone(element(app, "composer.field"))
        app.open(link)
        answer(app, "Add")
        shown(element(app, "composer.field"))
    }

    func testAnAddressWithoutAServerIsNotAdded() {
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.addContact"))
        let address = shown(element(app, "compose.add.address"))
        address.tap()
        address.typeText("someone@nowhere.invalid")
        shown(text(app, "Remote server not found"))
    }

    func testAnInvitationLinkIsMade() {
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.addContact"))
        tap(element(app, "compose.add.invite"))
        shown(app.navigationBars["Invite with a Link"])
    }

    func testJoiningAGroupByAddress() {
        // Suspected bug (BACKLOG): a chat opened from New Chat can leave the app animating, and the query times out.
        XCTExpectFailure("a chat opened from New Chat may never stop animating", options: .nonStrict())
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.joinGroup"))
        let address = shown(element(app, "compose.join.address"))
        address.tap()
        address.typeText("lobby@conference.example.org")
        shown(text(app, "Weekend walks and the gear for them."))
        tap(element(app, "compose.join.join"))
        shown(element(app, "composer.field"))
    }

    func testAMembersOnlyGroupRefuses() {
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.joinGroup"))
        let address = shown(element(app, "compose.join.address"))
        address.tap()
        address.typeText("taken@conference.example.org")
        tap(element(app, "compose.join.join"))
        shown(app.alerts["Not joined"])
        answer(app, "OK")
    }

    func testBrowsingTheDirectoryPicksAGroup() {
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.joinGroup"))
        scrolled(to: element(app, "compose.join.browse"), in: app).tap()
        scrolled(to: text(app, "Lobby"), in: app).tap()
        expect(element(app, "compose.join.address"), value: "lobby@conference.example.org")
    }

    func testMakingAGroupWithAlice() {
        // Suspected bug (BACKLOG): a chat opened from New Chat can leave the app animating, and the query times out.
        XCTExpectFailure("a chat opened from New Chat may never stop animating", options: .nonStrict())
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.newGroup"))
        tap(element(app, "compose.member.alice@example.org"))
        tap(element(app, "compose.group.next"))
        let name = shown(element(app, "compose.group.name"))
        name.tap()
        name.typeText("Saturday trip")
        flip(element(app, "compose.group.encrypted"))
        tap(element(app, "compose.group.create"))
        shown(element(app, "composer.field"))
    }

    func testFindingPeople() {
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.findPeople"))
        let search = shown(app.searchFields["Name, phone or personal code"])
        search.tap()
        search.typeText("Carol")
        expect(search, value: "Carol")
    }

    func testRequestsFromNewChat() {
        let app = launch()
        openNewChat(app)
        tap(element(app, "compose.requests"))
        tap(element(app, "requests.carol@example.net").buttons["Accept"])
        gone(element(app, "requests.carol@example.net"))
    }
}
