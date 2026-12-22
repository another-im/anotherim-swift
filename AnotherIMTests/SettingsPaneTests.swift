import SwiftUI
import XCTest
@testable import AnotherIM

@MainActor
final class SettingsPaneTests: XCTestCase {
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let bob = try! BareJID("bob@example.org") // swiftlint:disable:this force_try

    func testAGoneAccountsPageIsForgotten() {
        let pane = SettingsPane()
        pane.show(.account(ann)) { EmptyView() }
        pane.forget(accountsBut: [ann, bob])
        XCTAssertEqual(pane.page, .account(ann))
        pane.forget(accountsBut: [bob])
        XCTAssertNil(pane.page)
    }

    func testASectionIsKeptWhateverTheAccounts() {
        let pane = SettingsPane()
        pane.show(.appearance) { EmptyView() }
        pane.forget(accountsBut: [])
        XCTAssertEqual(pane.page, .appearance)
    }

    func testTheChatPaneClosesAChatOfAnAccountSwitchedOffOrRemoved() {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let pane = ChatPane()
        pane.show(ChatViewModel(appEnv: env, owner: ann, peer: bob))
        pane.closeUnlessEnabled(in: [AccountRecord(bareJID: ann, enabled: true), AccountRecord(bareJID: bob, enabled: false)])
        XCTAssertEqual(pane.chat?.owner, ann)
        pane.closeUnlessEnabled(in: [AccountRecord(bareJID: ann, enabled: false), AccountRecord(bareJID: bob, enabled: true)])
        XCTAssertNil(pane.chat)

        pane.show(ChatViewModel(appEnv: env, owner: ann, peer: bob))
        pane.closeUnlessEnabled(in: [AccountRecord(bareJID: bob, enabled: true)])
        XCTAssertNil(pane.chat)
    }
}
