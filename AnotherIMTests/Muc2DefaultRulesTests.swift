@testable import AnotherIM
import XCTest

final class Muc2DefaultRulesTests: XCTestCase {
    private let everyone = Muc2Hat.everyone
    private let editors = "urn:uuid:editors"

    func testARuleForTheSameHatAndCategoryIsReplacedInPlaceAndAnyOtherAddedAtTheEnd() {
        let rules = [
            TackyTypes.MuxDefaultRule(hat: everyone, level: "mentions"),
            TackyTypes.MuxDefaultRule(category: "news", hat: everyone, level: "all")
        ]
        let changed = Muc2DefaultRules.with(rules, TackyTypes.MuxDefaultRule(hat: everyone, level: "none"))
        XCTAssertEqual(changed.map(\.level), ["none", "all"])
        let added = Muc2DefaultRules.with(rules, TackyTypes.MuxDefaultRule(category: "news", hat: editors, level: "none"))
        XCTAssertEqual(added.count, 3)
        XCTAssertEqual(added.last?.hat, editors)
    }

    func testAHatIsNamedInWordsOrByTheRoomsOwnTitle() {
        let own = [TackyTypes.Hat(title: "Editors", uri: editors)]
        XCTAssertEqual(Muc2Hat.title(everyone, own: own), "Everyone")
        XCTAssertEqual(Muc2Hat.title(editors, own: own), "Editors")
        XCTAssertEqual(Muc2Hat.title("urn:other", own: own), "other", "a hat not in the list by the end of its URI")
    }
}
