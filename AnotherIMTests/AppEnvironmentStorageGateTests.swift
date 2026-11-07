import Foundation
import LocalAuthentication
import XCTest
@testable import AnotherIM

/// The person at the device as the gate asks for them: the sheet's answer
/// per policy, K2 kept, gone, or refused by the enclave.
@MainActor
private final class GatePerson {
    var available = true
    var biometrics = false
    /// The sheet's refusal under a policy; none confirms.
    var refusals: [LAPolicy: Error] = [:]
    var key: Data?
    var loadFails = false
    var makeFails = false
    private(set) var prompts: [LAPolicy] = []

    var keys: PresenceKeys {
        PresenceKeys(
            isAvailable: { self.available },
            hasBiometrics: { self.biometrics },
            isHardwareBacked: { false },
            authenticate: { _, policy, _ in
                self.prompts.append(policy)
                if let refusal = self.refusals[policy] { throw refusal }
            },
            load: { _ in
                if self.loadFails { throw CocoaError(.fileReadNoPermission) }
                return self.key
            },
            loadOrCreate: { _ in
                if self.makeFails { throw CocoaError(.featureUnsupported) }
                let made = self.key ?? Data(repeating: 0x42, count: 32)
                self.key = made
                return made
            },
            reset: { self.key = nil }
        )
    }
}

/// The gate's refusals and errors: a setup the backend or the person
/// refuses, an unlock with a call on the store a wake opened, the device
/// key gone, the sheet's fallback, no passcode, a failed or a missing K2,
/// a split that fails, and each PIN setting the backend refuses.
@MainActor
final class AppEnvironmentStorageGateTests: XCTestCase {
    private var snapshot: EnvironmentSnapshot?
    private let split: [String: JSONValue] = ["slots": ["pin", "device"], "split": true, "mainSlots": ["pin", "device"]]

    override func setUp() async throws {
        try await super.setUp()
        snapshot = try EnvironmentSnapshot()
    }

    override func tearDown() async throws {
        try snapshot?.restore()
        try await super.tearDown()
    }

    private func environment(_ store: EnvironmentStore, _ person: GatePerson) async -> (AppEnvironment, FakeTransport) {
        let (env, transport) = gatedEnvironment(store, presence: person.keys)
        await env.bootstrap()
        return (env, transport)
    }

    // MARK: - The setup

    func testANewStoreWhoseK2TheDeviceWillNotMakeStaysOneTier() async throws {
        let person = GatePerson()
        person.makeFails = true
        let (env, transport) = await environment(EnvironmentStore(status: "plaintext"), person)
        let error = await env.setUpStore(pin: nil)
        XCTAssertNil(error)
        XCTAssertEqual(transport.calls("storage", "encrypt").count, 1)
        XCTAssertTrue(transport.calls("storage", "split").isEmpty)
    }

    func testASetupTheBackendRefusesSaysWhyAndStaysAtTheSetup() async throws {
        let store = EnvironmentStore(status: "plaintext")
        store.refuse("storage encrypt", "disk full")
        let (env, _) = await environment(store, GatePerson())
        let error = await env.setUpStore(pin: nil)
        XCTAssertEqual(error, "disk full")
        XCTAssertEqual(env.rootState, .setUp)
        XCTAssertFalse(env.pinGatePassed)

        let pinError = await env.setUpStore(pin: "135790")
        XCTAssertEqual(pinError, "disk full", "the PIN setup too")
        XCTAssertEqual(env.rootState, .setUp)
    }

    func testAPinSetupThePersonDoesNotConfirmEncryptsNothing() async throws {
        let person = GatePerson()
        person.refusals[.deviceOwnerAuthentication] = LAError(.userCancel)
        let (env, transport) = await environment(EnvironmentStore(status: "plaintext"), person)
        let error = await env.setupPin("135790")
        XCTAssertFalse(error?.isEmpty ?? true, "the person is told why the sheet matters")
        XCTAssertTrue(transport.calls("storage", "encrypt").isEmpty)
    }

    // MARK: - Unlocking

    func testAPinUnlockWithACallOnTheStoreAWakeOpenedWaitsForTheCall() async throws {
        let person = GatePerson()
        person.available = false
        let store = EnvironmentStore(status: "unlocked", info: ["slots": ["pin", "device"]])
        let (env, transport) = await environment(store, person)
        let room = "club-call@conference.example.org"
        transport.emit("groupcall", "Joined", acc: "me@example.org", ["jid": .string(room), "chat": "club@conference.example.org"])
        await waitUntil { @MainActor in env.calls?.hasLiveCall == true }

        let result = await env.unlock(pin: "135790")
        guard case .refused(let text) = result else { return XCTFail("\(result)") }
        XCTAssertFalse(text.isEmpty)
        let systemRefusal = await env.unlockWithSystem()
        XCTAssertEqual(systemRefusal, text, "the system unlock waits too")
        XCTAssertTrue(transport.calls("storage", "lock").isEmpty, "locking would drop the call")
        XCTAssertTrue(transport.calls("storage", "unlock").isEmpty)

        transport.emit("groupcall", "Left", acc: "me@example.org", ["jid": .string(room), "reason": "left"])
        await waitUntil { @MainActor in env.calls?.hasLiveCall == false }
        let opened = await env.unlock(pin: "135790")
        XCTAssertEqual(opened, .opened)
        let order = transport.sentMethods.filter { $0 == "storage lock" || $0 == "storage unlock" }
        XCTAssertEqual(order, ["storage lock", "storage unlock"], "locked first, so the PIN is checked")
    }

    func testASystemUnlockWithoutTheDeviceKeySaysSoAndSendsNothing() async throws {
        let person = GatePerson()
        person.available = false
        let (env, transport) = await environment(EnvironmentStore(status: "locked"), person)
        AppDeviceKey.reset()
        let error = await env.unlockWithSystem()
        XCTAssertFalse(error?.isEmpty ?? true)
        XCTAssertTrue(transport.calls("storage", "unlock").isEmpty)
    }

    func testAPinOfBeforeThatWillNotClearStillOpensAndACancelledSheetOpensNothing() async throws {
        let person = GatePerson()
        person.key = Data(repeating: 0x42, count: 32)
        let store = EnvironmentStore(status: "locked", info: split)
        store.refuse("storage clear_pin")
        let (env, _) = await environment(store, person)
        let opened = await env.unlockWithSystem()
        XCTAssertNil(opened, "the slot stays for the next unlock to clear")
        XCTAssertTrue(env.pinGatePassed)

        await env.lock()
        person.refusals[.deviceOwnerAuthentication] = LAError(.userCancel)
        let cancelled = await env.unlockWithSystem()
        XCTAssertEqual(cancelled, "")
        XCTAssertFalse(env.pinGatePassed)
    }

    func testEnterPasscodeOnTheBiometricSheetAsksForThePasscode() async throws {
        let person = GatePerson()
        person.biometrics = true
        person.key = Data(repeating: 0x42, count: 32)
        person.refusals[.deviceOwnerAuthenticationWithBiometrics] = LAError(.userFallback)
        let (env, _) = await environment(EnvironmentStore(status: "locked", info: split), person)
        let result = await env.unlock(pin: "135790")
        XCTAssertEqual(result, .opened)
        XCTAssertEqual(person.prompts, [.deviceOwnerAuthenticationWithBiometrics, .deviceOwnerAuthentication])
    }

    func testASheetThatDidNotConfirmThePersonIsNoPinMissAndSaysWhy() async throws {
        let refusals: [Error] = [LAError(.passcodeNotSet), LAError(.authenticationFailed), CocoaError(.userCancelled)]
        var texts: [String] = []
        for refusal in refusals {
            let person = GatePerson()
            person.refusals[.deviceOwnerAuthentication] = refusal
            let (env, transport) = await environment(EnvironmentStore(status: "locked", info: split), person)
            let result = await env.unlock(pin: "135790")
            guard case .notPresent(let text) = result else { return XCTFail("\(refusal): \(result)") }
            XCTAssertFalse(text.isEmpty, "\(refusal)")
            texts.append(text)
            XCTAssertTrue(transport.calls("storage", "unlock").isEmpty)
        }
        XCTAssertNotEqual(texts[0], texts[1], "no passcode is told apart")
        XCTAssertEqual(texts[1], texts[2])
    }

    func testAK2ThatIsGoneOrWillNotOpenIsNoPinMiss() async throws {
        for failing in [false, true] {
            let person = GatePerson()
            person.loadFails = failing
            let (env, transport) = await environment(EnvironmentStore(status: "locked", info: split), person)
            let result = await env.unlock(pin: "135790")
            guard case .notPresent(let text) = result else { return XCTFail("\(result)") }
            XCTAssertFalse(text.isEmpty)
            XCTAssertTrue(transport.calls("storage", "unlock").isEmpty)
        }
    }

    func testAnUnsplitStoreStaysOneTierWhenK2CannotBeMadeOrTheSplitFails() async throws {
        let person = GatePerson()
        person.makeFails = true
        let unsplit: [String: JSONValue] = ["slots": ["pin", "device"]]
        let (env, transport) = await environment(EnvironmentStore(status: "locked", info: unsplit), person)
        let result = await env.unlock(pin: "135790")
        XCTAssertEqual(result, .opened)
        XCTAssertTrue(transport.calls("storage", "split").isEmpty, "no K2: one tier")

        let able = GatePerson()
        let store = EnvironmentStore(status: "locked", info: unsplit)
        store.refuse("storage split", "busy")
        let (other, otherTransport) = await environment(store, able)
        var splitting = false
        let opened = await other.unlock(pin: "135790") { splitting = true }
        XCTAssertEqual(opened, .opened, "the store is open; the next unlock splits it")
        XCTAssertTrue(splitting)
        XCTAssertEqual(otherTransport.calls("storage", "split").count, 1)
    }

    // MARK: - The PIN in Settings

    func testTurningThePinOnNeedsTheDeviceKeyAndThePerson() async throws {
        let person = GatePerson()
        person.key = Data(repeating: 0x42, count: 32)
        person.refusals[.deviceOwnerAuthentication] = LAError(.userCancel)
        let (env, transport) = await environment(EnvironmentStore(status: "unlocked", info: split), person)
        let cancelled = await env.setPin("135790")
        XCTAssertEqual(cancelled, "")

        AppDeviceKey.reset()
        let noKey = await env.setPin("135790")
        XCTAssertFalse(noKey?.isEmpty ?? true)
        XCTAssertTrue(transport.calls("storage", "set_pin").isEmpty)
    }

    func testTurningThePinOffTheBackendRefusesKeepsIt() async throws {
        let person = GatePerson()
        let store = EnvironmentStore(status: "unlocked", info: split)
        store.refuse("storage clear_pin", "no")
        let (env, _) = await environment(store, person)
        UserDefaults.standard.set(true, forKey: AppEnvironment.pinChosenKey)
        let error = await env.clearPin()
        XCTAssertEqual(error, "no")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppEnvironment.pinChosenKey))
        let chosen = await env.hasChosenPin()
        XCTAssertTrue(chosen)
    }
}
