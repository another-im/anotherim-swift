@testable import AnotherIM
import XCTest

final class NamesTests: XCTestCase {
    func testAnAuthorIsNamedByTheMapThenTheNickThenTheResourceThenTheLocalPart() {
        let names = ["room@muc.example/ann": "Ann", "bob@example.org": "bob@example.org"]
        XCTAssertEqual(MessageAuthors.authorOf(names, from: "room@muc.example/ann"), "Ann")
        XCTAssertEqual(MessageAuthors.authorOf(names, from: "room@muc.example/eve", nick: "Eve"), "Eve")
        XCTAssertEqual(MessageAuthors.authorOf(names, from: "room@muc.example/eve"), "eve")
        XCTAssertEqual(MessageAuthors.authorOf(names, from: "bob@example.org"), "bob", "the address the map stands in with is no name")
        XCTAssertNil(MessageAuthors.knownName(names, from: "bob@example.org"))
    }

    func testAContactIsNamedByTheFirstSourceThatGivesMoreThanTheAddress() {
        XCTAssertEqual(PeerName.resolve(jid: "ann@example.org", roster: " ", nick: "Annie", vcardFullName: "Ann Smith"), "Annie")
        XCTAssertEqual(PeerName.resolve(jid: "ann@example.org", vcardNickname: "a", chatName: "Chat"), "a")
        XCTAssertEqual(PeerName.resolve(jid: "ann@example.org", chatName: "ann@example.org"), "ann")
        XCTAssertEqual(PeerName.resolve(jid: "example.org"), "example.org")
        XCTAssertNil(PeerName.known(jid: "ann@example.org"))
    }
}
