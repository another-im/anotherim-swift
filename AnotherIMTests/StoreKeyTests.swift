import CryptoKit
import Foundation
import LocalAuthentication
import XCTest
@testable import AnotherIM

/// The PIN's rules, as anotherim-js `state/app-lock.ts` has them, and the
/// device key sealed under the Secure Enclave's key (in the simulator, the
/// software key under the same Keychain class).
final class PinPolicyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AppPinPolicy.defaults = UserDefaults(suiteName: "PinPolicyTests") ?? .standard
        AppPinPolicy.defaults.removePersistentDomain(forName: "PinPolicyTests")
    }

    override func tearDown() {
        AppPinPolicy.defaults.removePersistentDomain(forName: "PinPolicyTests")
        AppPinPolicy.defaults = .standard
        super.tearDown()
    }

    func testPredictablePinsAreRefusedAsTheWebClientDoes() {
        for pin in ["000000", "999999", "123456", "654321", "012345", "890123", "210987"] {
            XCTAssertNotNil(AppPinPolicy.strengthProblem(pin), pin)
        }
        for pin in ["12345", "1234567", "12a456"] {
            XCTAssertNotNil(AppPinPolicy.strengthProblem(pin), pin)
        }
        for pin in ["135790", "482913", "112233"] {
            XCTAssertNil(AppPinPolicy.strengthProblem(pin), pin)
        }
    }

    func testThreeMissesAreFreeThenTheWaitDoublesToFifteenMinutes() {
        XCTAssertEqual((0 ... 9).map { AppPinPolicy.waitAfter(failures: $0) }, [0, 0, 0, 30, 60, 120, 240, 480, 900, 900])
    }

    func testAMissStartsTheWaitAndASuccessClearsIt() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        for _ in 0 ..< 3 { AppPinPolicy.recordFailure(now: now) }
        XCTAssertEqual(AppPinPolicy.failures, 3)
        XCTAssertEqual(AppPinPolicy.remainingWait(now: now), 30)
        XCTAssertEqual(AppPinPolicy.remainingWait(now: now.addingTimeInterval(31)), 0)
        AppPinPolicy.recordSuccess()
        XCTAssertEqual(AppPinPolicy.failures, 0)
        XCTAssertEqual(AppPinPolicy.remainingWait(now: now), 0)
    }
}

final class DeviceKeyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AppDeviceKey.reset()
    }

    override func tearDown() {
        AppDeviceKey.reset()
        super.tearDown()
    }

    func testTheKeyIsMadeOnceAndReadBack() throws {
        XCTAssertNil(try AppDeviceKey.load())
        let key = try AppDeviceKey.loadOrCreate()
        XCTAssertEqual(key.count, AppDeviceKey.size)
        XCTAssertEqual(try AppDeviceKey.load(), key)
        XCTAssertEqual(try AppDeviceKey.loadOrCreate(), key, "never made twice")
        AppDeviceKey.reset()
        XCTAssertNil(try AppDeviceKey.load())
    }

    func testAPlainKeyFromBeforeMovesInWithTheSameBytes() throws {
        let legacy = Data((0 ..< 32).map { UInt8($0) })
        try AppSharedKeychain.saveData(
            legacy,
            service: AppSharedKeychain.storeKeyService,
            account: "device-key-v1",
            accessGroup: AppSharedConfiguration.keychainAccessGroup,
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        )
        XCTAssertEqual(try AppDeviceKey.load(), legacy, "the slots stay bound to the same bytes")
        let plain = try AppSharedKeychain.loadData(
            service: AppSharedKeychain.storeKeyService,
            account: "device-key-v1",
            accessGroup: AppSharedConfiguration.keychainAccessGroup
        )
        XCTAssertNil(plain, "the plain item is gone once the sealed copy opens")
        XCTAssertEqual(try AppDeviceKey.load(), legacy, "and the sealed copy is what is read from then on")
    }
}

/// K2, the key that needs the person: made once, read back only through a
/// context the person evaluated, and apart from K1. Run through the software
/// key (`softwareKeyForTests`): the simulator has an enclave, but its key
/// with `.userPresence` wants a person XCTest cannot be, so the enclave's
/// path is compiled, not run, here.
@MainActor
final class PresenceKeyTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        AppPresenceKey.softwareKeyForTests = true
        AppPresenceKey.reset()
        AppDeviceKey.reset()
    }

    override func tearDown() async throws {
        AppPresenceKey.reset()
        AppDeviceKey.reset()
        AppPresenceKey.softwareKeyForTests = false
        try await super.tearDown()
    }

    /// A context as `authenticate` leaves it, without the sheet the
    /// simulator under XCTest cannot show.
    private func evaluatedContext() -> LAContext {
        let context = LAContext()
        AppPresenceKey.vouch(for: context)
        return context
    }

    func testTheKeyIsMadeOnceAndReadBack() throws {
        let context = evaluatedContext()
        XCTAssertNil(try AppPresenceKey.load(context: context))
        let key = try AppPresenceKey.loadOrCreate(context: context)
        XCTAssertEqual(key.count, AppPresenceKey.size)
        XCTAssertEqual(try AppPresenceKey.load(context: context), key)
        XCTAssertEqual(try AppPresenceKey.loadOrCreate(context: evaluatedContext()), key, "never made twice")
        AppPresenceKey.reset()
        XCTAssertNil(try AppPresenceKey.load(context: context))
    }

    func testTheKeyIsNotHandedOutWithoutAnEvaluatedContext() throws {
        _ = try AppPresenceKey.loadOrCreate(context: evaluatedContext())
        XCTAssertThrowsError(try AppPresenceKey.load(context: LAContext())) { error in
            XCTAssertEqual(error as? AppPresenceKey.KeyError, .notAuthenticated)
        }
        XCTAssertThrowsError(try AppPresenceKey.loadOrCreate(context: LAContext()))
    }

    func testTheTwoKeysAreApartAndResetApart() throws {
        let callKey = try AppDeviceKey.loadOrCreate()
        let mainKey = try AppPresenceKey.loadOrCreate(context: evaluatedContext())
        XCTAssertNotEqual(callKey, mainKey)
        AppPresenceKey.reset()
        XCTAssertEqual(try AppDeviceKey.load(), callKey, "K1 stays when K2 goes")
        XCTAssertNil(try AppPresenceKey.load(context: evaluatedContext()))
    }

    func testTheSoftwareKeySaysSo() {
        XCTAssertFalse(AppPresenceKey.isHardwareBacked)
        XCTAssertFalse(PresenceKeys.system.isHardwareBacked())
        AppPresenceKey.softwareKeyForTests = false
        XCTAssertEqual(AppPresenceKey.isHardwareBacked, SecureEnclave.isAvailable)
    }
}
