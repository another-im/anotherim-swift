import XCTest

/// The Chats tab: its filters, a tag made and removed, search, the swipes
/// and the menu on a row, an invitation, contact requests.
@MainActor
final class ChatListUITests: XCTestCase {
    private let alice = "chatlist.chat.alice.smith@example.org"
    private let bob = "chatlist.chat.bob@example.org"
    private let hiking = "chatlist.chat.hiking.club@conference.example.org"

    override func setUp() {
        continueAfterFailure = false
    }

    func testFiltersShowTheUnreadAndTheGroups() {
        let app = launch()
        shown(element(app, alice), timeout: 10)
        tap(element(app, "chatlist.filter.unread"))
        gone(element(app, alice))
        shown(element(app, bob))
        tap(element(app, "chatlist.filter.groups"))
        gone(element(app, bob))
        shown(element(app, hiking))
        tap(element(app, "chatlist.filter.all"))
        shown(element(app, alice))
    }

    func testANewTagShowsItsChats() {
        let app = launch()
        tap(element(app, "chatlist.tags"), timeout: 10)
        tap(element(app, "tags.new"))
        let name = shown(element(app, "tags.name"))
        name.tap()
        name.typeText("Family")
        flip(shown(app.switches["bob"]))
        tap(element(app, "tags.save"))
        shown(app.staticTexts["Family"])
        close(app)
        tap(element(app, "chatlist.tag.tag-1"))
        shown(element(app, bob))
        gone(element(app, alice))
    }

    func testATagIsDeleted() {
        let app = launch()
        tap(element(app, "chatlist.tags"), timeout: 10)
        tap(element(app, "tags.new"))
        let name = shown(element(app, "tags.name"))
        name.tap()
        name.typeText("Later")
        tap(picker(app, "Show"))
        tap(button(app, "Groups"))
        flip(app.switches["Only Unread"])
        tap(element(app, "tags.save"))
        let row = shown(app.cells.containing(.staticText, identifier: "Later").firstMatch)
        row.swipeLeft()
        tap(button(app, "Delete"))
        gone(app.staticTexts["Later"])
    }

    func testSearchFindsAChat() {
        let app = launch()
        shown(element(app, alice), timeout: 10)
        app.swipeDown()
        let search = shown(app.searchFields.firstMatch)
        search.tap()
        search.typeText("Hiking")
        gone(element(app, bob))
        tap(element(app, hiking))
        shown(element(app, "composer.field"))
    }

    func testASwipePinsAChat() {
        let app = launch()
        let row = shown(element(app, bob), timeout: 10)
        row.swipeRight()
        tap(button(app, "Pin"))
        shown(row.descendants(matching: .any)["Pinned"])
    }

    func testASwipeMutesAChat() {
        let app = launch()
        let row = shown(element(app, bob), timeout: 10)
        row.swipeLeft()
        tap(button(app, "Mute"))
        shown(row.descendants(matching: .any)["Muted"])
    }

    func testASwipeClosesAChat() {
        let app = launch()
        let row = shown(element(app, hiking), timeout: 10)
        row.swipeLeft()
        tap(button(app, "Close"))
        gone(element(app, hiking))
    }

    func testTheMenuMarksReadAndBlocks() {
        let app = launch()
        let row = shown(element(app, bob), timeout: 10)
        row.press(forDuration: 1.2)
        tap(button(app, "Mark read"))
        row.press(forDuration: 1.2)
        tap(button(app, "Block…"))
        confirm(app, "Block")
        row.press(forDuration: 1.2)
        tap(button(app, "Unblock"))
        shown(element(app, bob))
    }

    func testTheMenuMutesForAnHour() {
        let app = launch()
        let row = shown(element(app, alice), timeout: 10)
        row.press(forDuration: 1.2)
        tap(button(app, "Mute…"))
        tap(button(app, "For 1 hour"))
        shown(row.descendants(matching: .any)["Muted"])
    }

    func testAnInvitationIsAccepted() {
        let app = launch()
        shown(text(app, "Group invitation"), timeout: 10)
        tap(element(app, "decision.accept"))
        gone(text(app, "Group invitation"))
    }

    func testContactRequestsAreAnswered() {
        let app = launch()
        tap(element(app, "chatlist.requests"), timeout: 10)
        // The request's identifier covers its buttons' (`decision.accept`).
        tap(element(app, "requests.carol@example.net").buttons["Accept"])
        gone(element(app, "requests.carol@example.net"))
        tap(element(app, "requests.stranger@example.com").buttons["Decline"])
        shown(text(app, "No requests"))
        close(app)
        shown(element(app, alice))
    }
}
