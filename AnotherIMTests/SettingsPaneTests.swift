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
}
