import XCTest
@testable import AnotherIM

/// anotherim-js state/stranger-name.ts `unvouchedName`: whose name stands with the address beside it
final class StrangerAddressTests: XCTestCase {
    private func row(_ fields: [String: JSONValue]) -> ChatEntry {
        var all: [String: JSONValue] = ["jid": "mallory@evil.example", "name": "Mom"]
        for (key, value) in fields { all[key] = value }
        return ChatEntry(.object(all))
    }

    func testANameTheyChoseAndNobodyVouchedForComesWithTheAddress() {
        XCTAssertEqual(row(["name_source": "carried"]).strangerAddress, "mallory@evil.example")
        XCTAssertEqual(row(["name_source": "pep", "source": "free"]).strangerAddress, "mallory@evil.example")
    }

    func testTheUsersOwnNameAndAContactsNickStandAlone() {
        XCTAssertNil(row(["name_source": "roster", "source": "roster"]).strangerAddress)
        XCTAssertNil(row(["name_source": "pep", "source": "roster"]).strangerAddress, "the user put that address in the roster")
        XCTAssertNil(row(["name_source": "carried", "name": ""]).strangerAddress, "no name: the address is the title already")
        XCTAssertNil(row(["name_source": "carried", "jid": "team@conference.example?join", "groupchat": true]).strangerAddress)
        XCTAssertNil(row(["name_source": "carried", "jid": "team@conference.example/Mom"]).strangerAddress, "a room's private chat")
        XCTAssertNil(row([:]).strangerAddress)
    }

    /// anotherim-js views/address-tag.ts `splitAddress`: what is left of the address at its narrowest
    func testTheAddressKeepsItsDomainOrItsLastTenCharacters() {
        XCTAssertEqual(ChatEntry.addressTail(of: "a@b.example"), "a@b.example", "short: whole")
        XCTAssertEqual(ChatEntry.addressTail(of: "galochnaya@another.im"), "@another.im")
        XCTAssertEqual(ChatEntry.addressTail(of: "mallory@a-very-long-domain.example"), "in.example")
        XCTAssertEqual(ChatEntry.addressTail(of: "no-at-sign-at-all.example"), "ll.example")
    }

    func testARequestStillLastIsTheRowsLine() {
        XCTAssertTrue(row(["last_message": ["timestamp": 1, "content": ["type": "subscription_request", "body": "hi"]]]).lastIsContactRequest)
        XCTAssertFalse(row(["last_message": ["timestamp": 1, "content": ["type": "text", "body": "hi"]]]).lastIsContactRequest)
    }
}
