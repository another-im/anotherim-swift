import XCTest
@testable import AnotherIM

final class SecretWordsTests: XCTestCase {
    private func row(_ state: String) -> ChatEntry {
        ChatEntry(["jid": "ann@example.org/Phone", "peer": "ann@example.org", "kind": "secret", "otr_state": .string(state)])
    }

    func testTheRowSaysWhereItStands() {
        XCTAssertEqual(SecretWords.listLine(row("pending")), "Wants a secret chat")
        XCTAssertEqual(SecretWords.listLine(row("awaiting")), "Waiting for their device…")
        XCTAssertEqual(SecretWords.listLine(row("finished")), "Secret chat ended")
        XCTAssertEqual(SecretWords.listLine(row("plaintext")), "Secret chat")
    }

    func testOnlyALiveConversationCanBeEnded() {
        XCTAssertTrue(row("encrypted").isLiveSecret)
        XCTAssertTrue(row("awaiting").isLiveSecret)
        XCTAssertFalse(row("pending").isLiveSecret)
        XCTAssertFalse(row("finished").isLiveSecret)
        XCTAssertFalse(ChatEntry(["jid": "ann@example.org", "otr_state": "encrypted"]).isLiveSecret)
    }

    func testTheGateSaysWhyNothingIsWritten() {
        XCTAssertEqual(SecretWords.gate(.finished(byPeer: true), failure: .unreadable, name: "Ann"), "Nothing can be sent until it is started again")
        XCTAssertEqual(SecretWords.gate(.encrypted(.smp), failure: nil, name: "Ann"), "Nothing can be sent until Ann is back online")
        XCTAssertEqual(SecretWords.gate(.plaintext, failure: nil, name: "Ann"), "The secret chat has ended")
        XCTAssertEqual(SecretWords.gate(.finished(byPeer: false), failure: .noAnswer, name: "Ann"), "Ann did not answer. Their app may be closed")
        XCTAssertEqual(SecretWords.gate(.awaiting, failure: .noAnswer, name: "Ann"), "Waiting for Ann…")
    }

    func testTheHeaderAndTheGateTellOneStory() {
        XCTAssertEqual(SecretWords.header(.plaintext, failure: nil, name: "Ann"), "Ended")
        XCTAssertEqual(SecretWords.header(.finished(byPeer: true), failure: .unreadable, name: "Ann"), "Ended by Ann")
        XCTAssertEqual(SecretWords.header(.finished(byPeer: false), failure: nil, name: "Ann"), "Ended")
        XCTAssertEqual(SecretWords.header(.encrypted(.manual), failure: nil, name: "Ann", isAway: true), "Offline")
        XCTAssertEqual(SecretWords.header(.finished(byPeer: false), failure: nil, name: "Ann", isAway: true), "Ended")
        XCTAssertEqual(SecretWords.header(.plaintext, failure: .noAnswer, name: "Ann"), "Did not answer")
        XCTAssertEqual(SecretWords.header(.awaiting, failure: nil, name: "Ann"), "Waiting…")
        XCTAssertEqual(SecretWords.header(.encrypted(.manual), failure: nil, name: "Ann"), "Verified")
        XCTAssertEqual(SecretWords.header(.encrypted(.untrusted), failure: nil, name: "Ann"), "Secret chat", "the strip asks to verify")
    }

    func testAReplyCarriesItsQuoteInTheWords() {
        XCTAssertEqual(SecretChat.reply("да", to: "> старое\nнорма\n\nсъедена"), "> норма\n> съедена\nда")
        XCTAssertEqual(SecretChat.reply("да", to: ""), "да")
        XCTAssertEqual(SecretChat.reply("да", to: "1\n2\n3\n4"), "> 1\n> 2\n> 3\nда")
    }
}

final class SecretDevicesTests: XCTestCase {
    private func device(_ features: [String], show: String = "available") -> TackyPresence {
        TackyPresence(["show": .string(show), "client": ["name": "x", "features": .array(features.map { .string($0) })]])
    }

    func testOnlyTheDevicesThatAnnounceItAreOffered() {
        let all = ["Phone": device(["urn:xmpp:otr:0"]), "Old": device(["urn:xmpp:ping"]), "Gone": device(["urn:xmpp:otr:0"], show: "offline")]
        XCTAssertEqual(SecretChat.devices(all, tagged: false).map(\.resource), ["Phone"])
    }

    func testWithNoneAnnouncingAnUnknownOrTaggedClientIsAsked() {
        XCTAssertEqual(SecretChat.devices(["New": device([]), "Old": device(["urn:xmpp:ping"])], tagged: false).map(\.resource), ["New"])
        XCTAssertEqual(SecretChat.devices(["Old": device(["urn:xmpp:ping"])], tagged: true).map(\.resource), ["Old"])
        XCTAssertTrue(SecretChat.devices(["Old": device(["urn:xmpp:ping"])], tagged: false).isEmpty)
    }
}
