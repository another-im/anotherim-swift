import XCTest

/// A room's info page: its topic and our nickname, the members' cards and
/// what we may do to them, its settings, the banned, inviting and leaving.
@MainActor
final class RoomUITests: XCTestCase {
    private let hiking = "hiking.club@conference.example.org"

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheRoomsInfoListsItsMembersByRank() {
        let app = launch()
        openDetails(app, hiking)
        shown(element(app, "details.topic"))
        shown(text(app, "Weekend walks and the gear for them."))
        scrolled(to: element(app, "details.member.Alice"), in: app)
        scrolled(to: element(app, "details.member.guest42"), in: app)
        scrolled(to: element(app, "details.absent.carol@example.net"), in: app)
    }

    func testChangingTheTopic() {
        let app = launch()
        openDetails(app, hiking)
        tap(element(app, "details.topic"))
        replace(app.alerts.textFields.firstMatch, with: "Sunday: the lake")
        answer(app, "Save")
        shown(text(app, "Sunday: the lake"))
    }

    func testAnEmptyNicknameIsRefused() {
        let app = launch()
        openDetails(app, hiking)
        tap(element(app, "details.nick"))
        replace(app.alerts.textFields.firstMatch, with: "")
        answer(app, "Save")
        shown(app.alerts["Not done"])
        answer(app, "OK")
        shown(element(app, "details.nick"))
    }

    func testBobBecomesAModerator() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.member.bob"), in: app).tap()
        scrolled(to: element(app, "details.action.makeModerator"), in: app).tap()
        gone(element(app, "details.action.makeModerator"))
        shown(element(app, "details.member.bob"))
    }

    func testRemovingAGuestTakesAReason() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.member.guest42"), in: app).tap()
        tap(element(app, "details.action.kick"))
        let reason = shown(app.alerts.textFields.firstMatch)
        reason.tap()
        reason.typeText("Spam")
        answer(app, "Remove from the group")
        gone(element(app, "details.member.guest42"))
    }

    func testAMembersCardOpensAChatWithThem() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.member.bob"), in: app).tap()
        tap(element(app, "details.member.message"))
        gone(element(app, "details.member.bob"))
        shown(element(app, "composer.field"))
    }

    func testAMembersCardCallsThem() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.member.bob"), in: app).tap()
        tap(element(app, "details.member.video"))
        shown(element(app, "call.status"))
        tap(element(app, "call.end"))
        tap(element(app, "call.close"))
    }

    func testAnAbsentMemberIsBanned() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.absent.carol@example.net"), in: app).tap()
        scrolled(to: element(app, "details.action.ban"), in: app).tap()
        answer(app, "Ban")
        gone(element(app, "details.absent.carol@example.net"))
    }

    func testGroupSettingsRenameTheRoom() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.roomSettings"), in: app).tap()
        replace(shown(app.textFields["Name"]), with: "Hiking and biking")
        tap(element(app, "details.roomSettings.save"))
        gone(element(app, "details.roomSettings.save"))
        shown(element(app, "details.roomSettings"))
    }

    func testGroupSettingsAskBeforeDroppingChanges() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.roomSettings"), in: app).tap()
        flip(shown(app.switches["Members only"]))
        tap(element(app, "details.roomSettings.cancel"))
        confirm(app, "Discard Changes")
        gone(element(app, "details.roomSettings.save"))
    }

    func testUnbanningEmptiesTheList() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.banned"), in: app).tap()
        tap(element(app, "details.unban.spam@example.com"))
        shown(text(app, "No one is banned"))
    }

    func testInvitingEveAddsHerToTheMembers() {
        let app = launch()
        openDetails(app, hiking)
        tap(element(app, "details.invite"))
        tap(element(app, "picker.eve@example.org"))
        tap(element(app, "picker.done"))
        scrolled(to: element(app, "details.member.eve"), in: app)
    }

    func testLeavingAsksFirst() {
        let app = launch()
        openDetails(app, hiking)
        scrolled(to: element(app, "details.leave"), in: app).tap()
        confirm(app, "Leave")
        gone(element(app, "details.leave"))
    }

    func testTheCallTileStartsTheRoomsCall() {
        let app = launch()
        openDetails(app, hiking)
        tap(element(app, "details.groupcall"))
        gone(element(app, "details.groupcall"))
    }
}
