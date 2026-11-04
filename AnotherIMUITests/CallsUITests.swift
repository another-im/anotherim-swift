import XCTest

/// The call screen (the fixture's calls have no media): calls placed from a
/// chat, New Call and the log, one coming in, one under way, a group's.
@MainActor
final class CallsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testAnAudioCallFromTheChatEndsAndCloses() {
        let app = launch()
        openChat(app, "alice.smith@example.org")
        tap(element(app, "conversation.audio"))
        shown(text(app, "Calling"))
        tap(element(app, "call.mute"))
        tap(element(app, "call.speaker"))
        tap(element(app, "call.end"))
        shown(element(app, "call.callAgain"))
        tap(element(app, "call.close"))
        gone(element(app, "call.status"))
        shown(element(app, "composer.field"))
    }

    func testCallAgainCallsOnceMore() {
        let app = launch("shell", ["-UITestCall", "ended"])
        shown(text(app, "No answer"), timeout: 10)
        tap(element(app, "call.callAgain"))
        shown(text(app, "Calling"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
    }

    func testAVideoCallFromNewCall() {
        let app = launch()
        tap(app.tabBars.buttons["Calls"], timeout: 10)
        tap(element(app, "calls.new"))
        tap(element(app, "newcall.video.alice@example.org"))
        shown(element(app, "call.camera"))
        tap(element(app, "call.camera"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
        shown(element(app, "calls.list"))
    }

    func testNewCallFindsByName() {
        let app = launch()
        tap(app.tabBars.buttons["Calls"], timeout: 10)
        tap(element(app, "calls.new"))
        let search = shown(app.searchFields.firstMatch)
        search.tap()
        search.typeText("Walker")
        shown(element(app, "newcall.audio.walker@example.org"))
        gone(element(app, "newcall.audio.alice@example.org"))
    }

    func testAnIncomingCallIsAnswered() {
        let app = launch("shell", ["-UITestCall", "incoming"])
        shown(text(app, "Incoming video call"), timeout: 10)
        tap(element(app, "call.accept"))
        gone(element(app, "call.accept"))
        tap(element(app, "call.end"))
        shown(text(app, "Call ended"))
        tap(element(app, "call.close"))
    }

    func testAnIncomingCallIsDeclined() {
        let app = launch("shell", ["-UITestCall", "incoming"])
        tap(element(app, "call.decline"), timeout: 10)
        shown(text(app, "Call declined"))
        tap(element(app, "call.close"))
        gone(element(app, "call.close"))
    }

    func testAMinimizedCallShowsTheBar() {
        let app = launch("shell", ["-UITestCall", "audio"])
        shown(element(app, "call.security"), timeout: 10)
        tap(element(app, "call.minimize"))
        tap(element(app, "call.bar"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
        gone(element(app, "call.bar"))
    }

    func testAVideoCallSwapsAndFlips() {
        let app = launch("shell", ["-UITestCall", "video"])
        tap(element(app, "call.tile"), timeout: 10)
        tap(element(app, "call.flip"))
        tap(element(app, "call.camera"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
    }

    func testAGroupCallShowsItsPeopleAndIsLeft() {
        let app = launch("shell", ["-UITestCall", "group"])
        shown(element(app, "call.group"), timeout: 10)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "call.participant").count, 4)
        tap(element(app, "call.mute"))
        tap(element(app, "call.minimize"))
        tap(element(app, "call.bar"))
        tap(element(app, "call.end"))
        gone(element(app, "call.group"))
    }

    func testCallingBackFromTheLog() {
        let app = launch()
        tap(app.tabBars.buttons["Calls"], timeout: 10)
        // The row's identifier covers its button's (`calls.callBack`): the button by its words.
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'calls.row' AND label ENDSWITH 'call'")).firstMatch)
        shown(element(app, "call.status"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
    }

    func testTheLogShowsMissedCalls() {
        let app = launch()
        tap(app.tabBars.buttons["Calls"], timeout: 10)
        // Alice's calls ended, were declined or failed; bob's include the missed.
        shown(app.staticTexts["Alice Smith"])
        tap(element(app, "calls.filter.missed"))
        gone(app.staticTexts["Alice Smith"])
        shown(app.staticTexts["bob"])
        tap(element(app, "calls.filter.all"))
        shown(app.staticTexts["Alice Smith"])
    }

    func testACallIsDeletedFromTheLog() {
        let app = launch()
        tap(app.tabBars.buttons["Calls"], timeout: 10)
        let first = shown(app.descendants(matching: .any).matching(identifier: "calls.row").firstMatch)
        let label = first.label
        first.swipeLeft()
        tap(button(app, "Delete"))
        gone(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'calls.row' AND label == %@", label)).firstMatch)
    }
}
