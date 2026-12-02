import XCTest
@testable import AnotherIM

final class AccountScopeTests: XCTestCase {
    func testAnAnswerAskedForUnderAnOlderSetIsDropped() throws {
        let ann = try BareJID("ann@example.org")
        let bob = try BareJID("bob@example.org")
        var scope = AccountScope()

        let first = scope.reset(to: [ann, bob])
        XCTAssertTrue(scope.isCurrent(first, owner: ann))

        let second = scope.reset(to: [ann])
        XCTAssertFalse(scope.isCurrent(first, owner: ann), "asked for before the set changed")
        XCTAssertTrue(scope.isCurrent(second, owner: ann))
        XCTAssertFalse(scope.isCurrent(second, owner: bob), "no longer enabled")

        scope.invalidate()
        XCTAssertFalse(scope.isCurrent(second))
        XCTAssertTrue(scope.contains(ann), "the set stays")
    }
}
