@testable import AnotherIM
import XCTest

final class ChatSendAsTests: XCTestCase {
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let bob = try! BareJID("bob@example.org") // swiftlint:disable:this force_try
    private let eve = try! BareJID("eve@example.org") // swiftlint:disable:this force_try

    func testOneAccountHasNoOther() {
        XCTAssertEqual(ChatSendAs.others(owner: ann, enabled: [ann], connected: [], holding: []), [])
    }

    func testOnlyConnectedAccountsWithThisChatAreOffered() {
        let found = ChatSendAs.others(owner: ann, enabled: [ann, bob, eve], connected: [bob, eve], holding: [eve])
        XCTAssertEqual(found, [eve])
    }

    func testAnAccountOfflineIsNotOfferedThoughItHasTheChat() {
        XCTAssertEqual(ChatSendAs.others(owner: ann, enabled: [ann, bob], connected: [], holding: [bob]), [])
    }
}
