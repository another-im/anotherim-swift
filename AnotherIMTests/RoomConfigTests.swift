import Foundation
import XCTest
@testable import AnotherIM

/// `RoomPreset`, `RoomConfigForm`, `RoomSettings` (GROUPCHATS-SPEC.md §3.1,
/// §5.7) and `RoomJoinError` (§3.2).
final class RoomConfigTests: XCTestCase {
    /// An owner form the way libtacky's form.tcl encodes it.
    private func form(_ fields: [[String: JSONValue]], type: String = "form") -> DataForm {
        DataForm(["type": .string(type), "title": "Configuration", "fields": .array(fields.map(JSONValue.object))])
    }

    private let prosodyLike: [[String: JSONValue]] = [
        ["var": "FORM_TYPE", "type": "hidden", "value": ["http://jabber.org/protocol/muc#roomconfig"]],
        ["var": "_fixed1", "type": "fixed", "value": ["Room settings"]],
        ["var": "muc#roomconfig_roomname", "type": "text-single", "label": "Name", "value": []],
        ["var": "muc#roomconfig_roomdesc", "type": "text-single", "value": [""]],
        ["var": "muc#roomconfig_membersonly", "type": "boolean", "value": ["0"]],
        ["var": "muc#roomconfig_whois", "type": "list-single", "value": ["moderators"],
            "options": [["label": "Moderators", "value": "moderators"], ["label": "Anyone", "value": "anyone"]]],
        ["var": "muc#roomconfig_publicroom", "type": "boolean", "value": ["true"]],
        ["var": "muc#roomconfig_persistentroom", "type": "boolean", "value": ["false"]],
        ["var": "muc#roomconfig_roomadmins", "type": "jid-multi", "value": []]
    ]

    // MARK: Presets

    func testPrivateGroupIsMembersOnlyAndNonAnonymous() {
        let values = RoomPreset.privateGroup.values(name: "Team", description: "Ours", password: nil)
        XCTAssertEqual(values["muc#roomconfig_membersonly"], ["1"])
        XCTAssertEqual(values["muc#roomconfig_whois"], ["anyone"])
        XCTAssertEqual(values["muc#roomconfig_publicroom"], ["0"])
        XCTAssertEqual(values["muc#roomconfig_persistentroom"], ["1"])
        XCTAssertEqual(values["muc#roomconfig_moderatedroom"], ["0"])
        XCTAssertEqual(values["muc#roomconfig_allowinvites"], ["0"])
        XCTAssertEqual(values["muc#roomconfig_changesubject"], ["0"])
        XCTAssertEqual(values["muc#roomconfig_roomname"], ["Team"])
        XCTAssertEqual(values["muc#roomconfig_roomdesc"], ["Ours"])
        XCTAssertEqual(values["muc#roomconfig_passwordprotectedroom"], ["0"])
        XCTAssertNil(values["muc#roomconfig_roomsecret"])
        XCTAssertTrue(RoomPreset.privateGroup.supportsEncryption)
    }

    func testPublicChannelIsOpenListedAndModerated() {
        let values = RoomPreset.publicChannel.values(name: "News", description: "", password: "  pw  ")
        XCTAssertEqual(values["muc#roomconfig_membersonly"], ["0"])
        XCTAssertEqual(values["muc#roomconfig_whois"], ["moderators"])
        XCTAssertEqual(values["muc#roomconfig_publicroom"], ["1"])
        XCTAssertEqual(values["muc#roomconfig_moderatedroom"], ["1"])
        XCTAssertEqual(values["muc#roomconfig_allowinvites"], ["1"])
        XCTAssertEqual(values["muc#roomconfig_passwordprotectedroom"], ["1"])
        XCTAssertEqual(values["muc#roomconfig_roomsecret"], ["pw"], "trimmed")
        XCTAssertFalse(RoomPreset.publicChannel.supportsEncryption)
    }

    // MARK: Submission

    func testSubmissionFillsTheFormsFieldsAndReportsTheRest() {
        let source = form(prosodyLike)
        let submission = RoomConfigForm.submission(from: source, values: RoomPreset.privateGroup.values(name: "Team", description: "d", password: nil))
        let fields = submission.form["fields"]?.arrayValue ?? []
        XCTAssertEqual(submission.form["type"], "submit")
        XCTAssertEqual(submission.form["title"], "Configuration", "the rest of the form rides along")
        XCTAssertEqual(fields.count, prosodyLike.count, "no field dropped, none added")
        func value(_ variable: String) -> JSONValue? { fields.first { $0["var"].stringValue == variable }?["value"] }
        XCTAssertEqual(value("FORM_TYPE"), ["http://jabber.org/protocol/muc#roomconfig"], "hidden kept as it was")
        XCTAssertEqual(value("muc#roomconfig_roomname"), ["Team"])
        XCTAssertEqual(value("muc#roomconfig_membersonly"), ["1"])
        XCTAssertEqual(value("muc#roomconfig_whois"), ["anyone"])
        XCTAssertEqual(value("muc#roomconfig_publicroom"), ["0"])
        XCTAssertEqual(value("muc#roomconfig_roomadmins"), [], "untouched")
        XCTAssertTrue(submission.skipped.contains("muc#roomconfig_moderatedroom"))
        XCTAssertTrue(submission.skipped.contains("mam"))
        XCTAssertFalse(submission.skipped.contains("muc#roomconfig_whois"))
        XCTAssertEqual(submission.skipped, submission.skipped.sorted())
    }

    func testBooleansAreNormalisedAndMultiValuesKept() {
        let source = form([
            ["var": "flag", "type": "boolean", "value": []],
            ["var": "multi", "type": "jid-multi", "value": []],
            ["var": "single", "type": "text-single", "value": []]
        ])
        let submission = RoomConfigForm.submission(from: source, values: ["flag": ["TRUE", "0"], "multi": ["a@b", "c@d"], "single": ["x", "y"]])
        let fields = submission.form["fields"]?.arrayValue ?? []
        XCTAssertEqual(fields[0]["value"], ["1"], "one boolean, normalised")
        XCTAssertEqual(fields[1]["value"], ["a@b", "c@d"])
        XCTAssertEqual(fields[2]["value"], ["x"], "a single-valued field takes one")
        XCTAssertEqual(RoomConfigForm.booleanWord("yes"), "1")
        XCTAssertEqual(RoomConfigForm.booleanWord("on"), "1")
        XCTAssertEqual(RoomConfigForm.booleanWord("nope"), "0")
    }

    func testAnEmptyFormSkipsEverything() {
        let submission = RoomConfigForm.submission(from: DataForm(.object([:])), values: ["a": ["1"]])
        XCTAssertEqual(submission.form["type"], "submit")
        XCTAssertEqual(submission.form["fields"], [])
        XCTAssertEqual(submission.skipped, ["a"])
    }

    func testAFieldWithoutAVarIsNeverAnswered() {
        let submission = RoomConfigForm.submission(from: form([["type": "text-single", "value": ["keep"]]]), values: ["": ["x"]])
        XCTAssertEqual(submission.form["fields"]?.arrayValue.first?["value"], ["keep"])
    }

    // MARK: Settings

    func testSettingsReadTheFieldsThereAndLeaveTheRestNil() {
        let settings = RoomSettings(form: form(prosodyLike))
        XCTAssertEqual(settings.name, "")
        XCTAssertEqual(settings.description, "")
        XCTAssertEqual(settings.membersOnly, false)
        XCTAssertEqual(settings.publicRoom, true, "true reads as on")
        XCTAssertEqual(settings.persistent, false)
        XCTAssertEqual(settings.whois, "moderators")
        XCTAssertNil(settings.moderated, "the server has no such field")
        XCTAssertNil(settings.password)
        XCTAssertFalse(settings.allowsEncryption)
    }

    func testChangesListOnlyWhatMoved() {
        let original = RoomSettings(form: form(prosodyLike))
        var edited = original
        XCTAssertEqual(edited.changes(from: original), [:])
        edited.name = "New"
        edited.membersOnly = true
        edited.whois = "anyone"
        edited.moderated = true // absent from the server: still sent; the submission will skip it
        XCTAssertEqual(edited.changes(from: original), [
            "muc#roomconfig_roomname": ["New"],
            "muc#roomconfig_membersonly": ["1"],
            "muc#roomconfig_whois": ["anyone"],
            "muc#roomconfig_moderatedroom": ["1"]
        ])
    }

    func testEncryptionWarning() {
        var encrypted = RoomSettings()
        encrypted.membersOnly = true
        encrypted.whois = "anyone"
        XCTAssertTrue(encrypted.allowsEncryption)
        var opened = encrypted
        opened.membersOnly = false
        XCTAssertTrue(opened.disablesEncryption(comparedTo: encrypted))
        var anonymous = encrypted
        anonymous.whois = "moderators"
        XCTAssertTrue(anonymous.disablesEncryption(comparedTo: encrypted))
        var renamed = encrypted
        renamed.name = "x"
        XCTAssertFalse(renamed.disablesEncryption(comparedTo: encrypted))
        XCTAssertFalse(opened.disablesEncryption(comparedTo: opened), "already open: nothing to lose")
        XCTAssertTrue(RoomSettings().allowsEncryption, "unknown fields do not raise a false alarm")
    }

    // MARK: Join errors

    func testJoinErrorsAreReadFromTheConditionOrThePhrase() {
        XCTAssertEqual(RoomJoinError("not-authorized"), .passwordRequired)
        XCTAssertEqual(RoomJoinError("Password required to enter"), .passwordRequired)
        XCTAssertEqual(RoomJoinError("conflict: Nickname is in use"), .nickConflict)
        XCTAssertEqual(RoomJoinError("registration-required"), .membersOnly)
        XCTAssertEqual(RoomJoinError("feature-not-implemented"), .unsupported)
        XCTAssertEqual(RoomJoinError(condition: "feature-not-implemented", text: ""), .unsupported)
        XCTAssertEqual(RoomJoinError("Membership is required to enter this room"), .membersOnly)
        XCTAssertEqual(RoomJoinError("forbidden"), .banned)
        XCTAssertEqual(RoomJoinError("You have been banned from this room"), .banned)
        XCTAssertEqual(RoomJoinError("item-not-found"), .notFound)
        XCTAssertEqual(RoomJoinError("gone"), .notFound)
        XCTAssertEqual(RoomJoinError("remote-server-timeout"), .timeout)
        XCTAssertEqual(RoomJoinError("service-unavailable"), .unavailable)
        XCTAssertEqual(RoomJoinError("Maximum number of occupants reached"), .unavailable)
        XCTAssertEqual(RoomJoinError("not-allowed"), .notAllowed)
        XCTAssertEqual(RoomJoinError("  something odd  "), .other("something odd"))
        XCTAssertEqual(RoomJoinError(""), .other(""))
    }

    func testJoinErrorsDoNotMatchOnInnocentWords() {
        XCTAssertEqual(RoomJoinError("joined successfully but then failed"), .other("joined successfully but then failed"), "'full' inside 'successfully'")
        XCTAssertEqual(RoomJoinError("undergone maintenance"), .other("undergone maintenance"), "'gone' inside a word")
    }

    func testJoinErrorMessagesAndRetry() {
        XCTAssertFalse(RoomJoinError.passwordRequired.message.isEmpty)
        XCTAssertTrue(RoomJoinError.other("boom").message.contains("boom"))
        XCTAssertFalse(RoomJoinError.other("").message.isEmpty)
        XCTAssertTrue(RoomJoinError.timeout.isRetryable)
        XCTAssertTrue(RoomJoinError.other("x").isRetryable)
        XCTAssertFalse(RoomJoinError.banned.isRetryable)
        XCTAssertFalse(RoomJoinError.passwordRequired.isRetryable)
    }

    func testSuggestedNick() {
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "anna"), "anna_")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "anna_"), "anna2")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "anna2"), "anna3")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "anna9"), "anna10")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "2024"), "2024_", "all digits: no stem to count on")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "  "), "guest")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "x99999999999999999999"), "x99999999999999999999_", "too big to count")
        XCTAssertEqual(RoomJoinError.suggestedNick(after: "Борис٣"), "Борис٣_", "non-ASCII digits are letters here")
    }
}
