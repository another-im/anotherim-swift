import Foundation
import Security
import XCTest
@testable import AnotherIM

/// The shared Keychain items: a value written is read back, a second write
/// replaces it in place, and an item never written reads as none.
final class AppSharedKeychainTests: XCTestCase {
    private let service = "im.narayana.anotherim.tests.keychain"
    private let account = "item-\(UUID().uuidString)"

    override func tearDownWithError() throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(query as CFDictionary)
        try super.tearDownWithError()
    }

    func testAnItemIsWrittenReplacedAndReadBack() throws {
        XCTAssertNil(try AppSharedKeychain.loadData(service: service, account: account))
        try AppSharedKeychain.saveData(Data([1]), service: service, account: account, accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        try AppSharedKeychain.saveData(Data([2]), service: service, account: account, accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        XCTAssertEqual(try AppSharedKeychain.loadData(service: service, account: account), Data([2]))
        XCTAssertEqual(AppSharedKeychain.storeKeyService, "im.narayana.anotherim.tacky.tests", "tests never touch the app's own key")
    }
}
