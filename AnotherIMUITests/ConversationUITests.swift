import XCTest

/// The chat with Alice and a room: a message's menu (reply, edit, delete,
/// react, pin, select, forward, info), the composer's menus (stickers, a
/// time to send at, no sound), search, mentions and the room's topic.
/// The microphone and the camera are left alone: they ask the system first.
@MainActor
final class ConversationUITests: XCTestCase {
    private let alice = "alice.smith@example.org"

    override func setUp() {
        continueAfterFailure = false
    }

    /// A message's menu, by the message's words.
    private func menu(_ app: XCUIApplication, _ words: String, _ item: String) {
        scrolledDown(to: bubble(app, words), in: app).press(forDuration: 1.2)
        tap(button(app, item))
    }

    /// The transcript scrolls back to older messages.
    @discardableResult
    private func scrolledDown(to element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        var swipes = 0
        while !((element.exists || element.waitForExistence(timeout: 1)) && element.isHittable), swipes < 6 {
            app.swipeDown(velocity: .slow)
            swipes += 1
        }
        return shown(element, timeout: 1)
    }

    private func type(_ app: XCUIApplication, _ words: String) {
        let field = element(app, "composer.field")
        field.tap()
        field.typeText(words)
    }

    func testAReplyIsSent() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Forwarding the weather", "Reply")
        type(app, "Thanks for the forecast")
        tap(element(app, "composer.send"))
        shown(bubble(app, "Thanks for the forecast"))
    }

    func testAReplyIsCancelled() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Forwarding the weather", "Reply")
        tap(button(app, "Cancel"))
        gone(button(app, "Cancel"))
    }

    func testOwnMessageIsEdited() {
        let app = launch()
        openChat(app, alice)
        menu(app, "On my way", "Edit")
        expect(element(app, "composer.field"), value: "On my way")
        replace(element(app, "composer.field"), with: "On my way, five minutes")
        tap(element(app, "composer.send"))
        shown(bubble(app, "On my way, five minutes"))
    }

    func testOwnMessageIsDeletedForEveryone() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Bringing coffee", "Delete for everyone…")
        confirm(app, "Delete")
        gone(bubble(app, "Bringing coffee"))
    }

    func testAReactionFromTheWholeSet() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Forwarding the weather", "More reactions…")
        tap(app.buttons["😀"].firstMatch)
        shown(text(app, "😀"))
    }

    func testAQuickReaction() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Forwarding the weather", "❤️")
        shown(text(app, "❤️"))
    }

    func testAMessageIsPinnedAndUnpinned() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Forwarding the weather", "Pin")
        tap(element(app, "conversation.pinned"))
        tap(element(app, "conversation.unpin"))
        gone(element(app, "conversation.pinned"))
    }

    func testSelectingMessages() {
        let app = launch()
        openChat(app, alice)
        menu(app, "On my way", "Select")
        shown(text(app, "1 selected"))
        bubble(app, "Bringing coffee").tap()
        shown(text(app, "2 selected"))
        tap(button(app, "Cancel"))
        shown(element(app, "composer.field"))
    }

    func testAMessageIsForwarded() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Forwarding the weather", "Forward")
        tap(element(app, "picker.bob@example.org"))
        tap(element(app, "picker.done"))
        gone(element(app, "picker.done"))
    }

    func testAMessagesInfo() {
        let app = launch()
        openChat(app, alice)
        menu(app, "On my way", "Info")
        shown(text(app, "Encryption"))
        app.swipeDown(velocity: .fast)
        shown(element(app, "composer.field"))
    }

    func testAFailedMessageIsSentAgain() {
        let app = launch()
        openChat(app, alice)
        menu(app, "Did you get this?", "Retry")
        shown(bubble(app, "Did you get this?"))
    }

    func testSearchInTheChatJumpsToAMessage() {
        let app = launch()
        openChat(app, alice)
        tap(element(app, "conversation.search"))
        let search = shown(app.searchFields["Search in chat"])
        search.typeText("forecast")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'forecast'")).firstMatch)
        gone(app.searchFields["Search in chat"])
    }

    func testAStickerSheetOpens() {
        let app = launch()
        openChat(app, alice)
        tap(element(app, "composer.attach"))
        tap(button(app, "Sticker"))
        shown(app.navigationBars["Stickers"])
        close(app)
        gone(app.navigationBars["Stickers"])
    }

    func testAMessageIsScheduled() {
        let app = launch()
        openChat(app, alice)
        type(app, "See you tomorrow")
        element(app, "composer.send").press(forDuration: 1.2)
        tap(button(app, "Schedule…"))
        tap(element(app, "composer.schedule"))
        gone(element(app, "composer.schedule"))
    }

    func testAMessageGoesWithoutASound() {
        let app = launch()
        openChat(app, alice)
        type(app, "Quietly now")
        element(app, "composer.send").press(forDuration: 1.2)
        tap(button(app, "Send without sound"))
        shown(bubble(app, "Quietly now"))
    }

    func testEncryptionIsTurnedOffFromTheLock() {
        let app = launch()
        openChat(app, alice)
        element(app, "conversation.lock").press(forDuration: 1.2)
        tap(button(app, "No encryption"))
        confirm(app, "Turn Off")
        shown(element(app, "composer.field"))
    }

    func testAMentionInARoom() {
        let app = launch()
        openChat(app, "hiking.club@conference.example.org")
        type(app, "Hi @b")
        tap(button(app, "bob"))
        expect(element(app, "composer.field"), value: "Hi @bob ")
    }

    func testARoomsTopicOpensItsInfo() {
        let app = launch()
        openChat(app, "hiking.club@conference.example.org")
        tap(element(app, "conversation.topic"))
        element(app, "conversation.topic").press(forDuration: 1.2)
        tap(button(app, "Info"))
        shown(element(app, "details.topic"))
    }

    func testARoomMessageMentionsItsSender() {
        let app = launch()
        openChat(app, "hiking.club@conference.example.org")
        menu(app, "Forwarding the weather", "Mention")
        expect(element(app, "composer.field"), value: "@Alice Smith ")
    }
}
