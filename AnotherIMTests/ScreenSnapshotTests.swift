import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import CallsCore
import CallsUI
import LockCore
import LockUI
import OnboardingUI
import SecurityCore
import SecurityUI
import SettingsUI
import SwiftUI
import XCTest
@testable import AnotherIM

/// The screens over the fixtures, light and dark, against their pictures
/// (`Snapshot.swift`). Only screens with no "today" or "yesterday" in them:
/// the fixtures' clock is fixed, the day the test runs is not.
@MainActor
final class ScreenSnapshotTests: XCTestCase {
    private let chat = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)

    /// Light and dark, in the app's accent as `LiveRoot` gives it.
    private func both(_ name: String, _ view: () -> some View) {
        assertSnapshot(view().tint(AccentChoice.indigo.color), named: "\(name)-light")
        assertSnapshot(view().tint(AccentChoice.indigo.color), named: "\(name)-dark", dark: true)
    }

    func testTheLockScreen() {
        both("lock") { LockScreen(model: LockModel(mode: .unlock, client: .fixture(needsPin: true))) }
    }

    func testTheWelcome() {
        both("welcome") { WelcomeView(client: .fixture()) }
    }

    func testAddingAnAccount() {
        both("add-account") { NavigationStack { AddAccountView(client: .fixture()) } }
    }

    func testTheSettings() {
        both("settings") { NavigationStack { SettingsView(settings: .fixture(), accounts: .fixture()) } }
    }

    func testAnAccountsKeys() {
        both("account-security") { NavigationStack { AccountSecurityView(account: Fixtures.account, client: .fixture()) } }
    }

    func testAChatsEncryption() {
        both("chat-security") { NavigationStack { ChatSecurityView(model: ChatSecurityModel(chat: chat, client: .fixture())) } }
    }

    func testANewCall() {
        both("new-call") { NavigationStack { NewCallView(model: NewCallModel(client: .fixture())) } }
    }
}
