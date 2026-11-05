import XCTest

/// A contact's info page, opened from the chat's header: the tiles, renaming,
/// muting, blocking, removing, encryption and the status shared.
@MainActor
final class ChatDetailsUITests: XCTestCase {
    private let alice = "alice.smith@example.org"

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheHeaderOpensTheContactsInfo() {
        let app = launch()
        openDetails(app, alice)
        shown(element(app, "details.audio"))
        shown(element(app, "details.video"))
        shown(text(app, "Packing for Saturday"))
        shown(text(app, alice))
    }

    func testRenamingAContactChangesItsName() {
        let app = launch()
        openDetails(app, alice)
        tap(element(app, "details.edit"))
        replace(element(app, "details.name"), with: "Ally")
        tap(element(app, "details.name.save"))
        gone(element(app, "details.name"))
        shown(app.staticTexts["Ally"])
    }

    func testMutingAContactSaysMuted() {
        let app = launch()
        openDetails(app, alice)
        tap(element(app, "details.mute"))
        tap(button(app, "For 1 hour"))
        shown(text(app, "Muted"))
    }

    func testBlockingAsksFirstThenOffersUnblock() {
        let app = launch()
        openDetails(app, alice)
        scrolled(to: element(app, "details.block"), in: app).tap()
        confirm(app, "Block")
        scrolled(to: element(app, "details.unblock"), in: app).tap()
        scrolled(to: element(app, "details.block"), in: app)
    }

    func testRemovingAContactClosesTheirChat() {
        let app = launch()
        openDetails(app, alice)
        scrolled(to: element(app, "details.removeContact"), in: app).tap()
        confirm(app, "Remove")
        // #14: their chat goes too, and its page.
        gone(element(app, "details.removeContact"))
        gone(element(app, "composer.field"))
    }

    func testTurningEncryptionOffAsksFirst() {
        let app = launch()
        openDetails(app, alice)
        let toggle = scrolled(to: element(app, "details.encrypted"), in: app)
        expect(toggle, value: "1")
        flip(toggle)
        confirm(app, "Turn Off")
        expect(toggle, value: "0")
    }

    func testSearchGoesBackToTheChatWithItsSearch() {
        let app = launch()
        openDetails(app, alice)
        tap(element(app, "details.search"))
        shown(app.searchFields["Search in chat"])
        shown(element(app, "composer.field"))
    }

    func testTheAudioTileStartsACall() {
        let app = launch()
        openDetails(app, alice)
        tap(element(app, "details.audio"))
        shown(element(app, "call.status"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
        gone(element(app, "call.status"))
    }

    func testTheMoreMenuCopiesTheAddress() {
        let app = launch()
        openDetails(app, alice)
        tap(element(app, "details.more"))
        tap(element(app, "details.copy"))
        gone(element(app, "details.copy"))
        tap(element(app, "details.more"))
        tap(element(app, "details.refresh"))
        shown(element(app, "details.audio"))
    }

    func testAcceptingFranksRequestSharesOurStatus() {
        let app = launch()
        openDetails(app, "frank.miller@example.org")
        scrolled(to: text(app, "Wants to see your status"), in: app)
        tap(element(app, "decision.accept"))
        gone(text(app, "Wants to see your status"))
    }

    func testAStrangerCanBeAddedFromTheirInfo() {
        let app = launch()
        openDetails(app, "grace@example.org")
        scrolled(to: button(app, "Add to contacts"), in: app).tap()
        scrolled(to: button(app, "Cancel my request"), in: app).tap()
        scrolled(to: button(app, "Ask to see their status"), in: app)
    }
}
