import AnotherModels
import Foundation
import LocalAuthentication
import XCTest
@testable import AnotherIM

/// `LockClient.live` and `.newPin`: the gate's questions, the setup, each
/// outcome of an unlock, the system's unlock, the reset and a new PIN.
@MainActor
final class LockLiveTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        AppDeviceKey.reset()
        _ = try AppDeviceKey.loadOrCreate()
        UserDefaults.standard.removeObject(forKey: AppEnvironment.pinChosenKey)
    }

    override func tearDown() async throws {
        AppDeviceKey.reset()
        UserDefaults.standard.removeObject(forKey: AppEnvironment.pinChosenKey)
        try await super.tearDown()
    }

    /// A locked one-tier store with a PIN slot, and nobody to ask for (no passcode).
    private func locked(_ person: StandInPerson, _ answers: Answers) async throws -> (LockClient, FakeTransport) {
        person.available = false
        answers["storage status"] = "locked"
        answers["storage info"] = ["slots": ["pin", "device"]]
        let (env, transport, _) = try await liveEnvironment(answers, presence: person.keys)
        return (LockClient.live(env), transport)
    }

    func testTheGatesQuestions() async throws {
        let person = StandInPerson()
        let answers = Answers()
        answers["storage status"] = "locked"
        answers["storage info"] = ["slots": ["pin", "device"]]
        let (env, _, _) = try await liveEnvironment(answers, presence: person.keys)
        let client = LockClient.live(env)
        _ = client.biometry()

        XCTAssertTrue(client.canAskForThePerson())
        person.available = false
        XCTAssertFalse(client.canAskForThePerson())

        XCTAssertFalse(client.needsPin(), "nothing read of the store yet")
        UserDefaults.standard.set(true, forKey: AppEnvironment.pinChosenKey)
        await env.refreshAppState()
        XCTAssertTrue(client.needsPin(), "a PIN chosen, and its slot")
    }

    func testANewStoreIsSetUpWithOrWithoutAPin() async throws {
        let person = StandInPerson()
        person.available = false
        let answers = Answers()
        answers["storage status"] = "plaintext"
        let (env, transport, _) = try await liveEnvironment(answers, presence: person.keys)
        let client = LockClient.live(env)

        let plain = await client.setUp(nil)
        XCTAssertNil(plain)
        XCTAssertEqual(transport.calls("storage", "encrypt").count, 1)
        XCTAssertNil(transport.args("storage", "encrypt")["pin"].string, "no PIN: the device key alone")

        let withPin = await client.setUp("135790")
        XCTAssertNil(withPin)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppEnvironment.pinChosenKey))
    }

    func testAnUnlockOpensOrSaysWhyNot() async throws {
        let person = StandInPerson()
        let answers = Answers()
        let (client, transport) = try await locked(person, answers)

        let opened = await client.unlock("135790") {}
        XCTAssertEqual(opened, .opened)
        XCTAssertEqual(transport.args("storage", "unlock")["pin"].stringValue, "135790")

        answers.refuse("storage unlock", "incorrect pin")
        let refused = await client.unlock("000000") {}
        XCTAssertEqual(refused, .refused("incorrect pin"))

        person.available = true
        person.refusal = LAError(.userCancel)
        let cancelled = await client.unlock("135790") {}
        XCTAssertEqual(cancelled, .notPresent(""), "a cancelled sheet is no miss")
    }

    func testTheSystemsUnlock() async throws {
        let person = StandInPerson()
        let answers = Answers()
        let (client, transport) = try await locked(person, answers)

        let opened = await client.unlockWithSystem {}
        XCTAssertNil(opened)
        XCTAssertNotNil(transport.args("storage", "unlock")["key"].string, "the device key")

        answers.refuse("storage unlock", "bad key")
        let refused = await client.unlockWithSystem {}
        XCTAssertEqual(refused, "bad key")
    }

    func testTheStoreIsResetOrSaysWhyNot() async throws {
        let person = StandInPerson()
        let answers = Answers()
        let (client, transport) = try await locked(person, answers)

        let reset = await client.reset()
        XCTAssertNil(reset)
        XCTAssertEqual(transport.calls("storage", "destroy").count, 1)

        answers.refuse("storage destroy", "busy")
        let refused = await client.reset()
        XCTAssertEqual(refused, "busy")
    }

    func testANewPinIsSetOnTheOpenStore() async throws {
        let person = StandInPerson()
        let answers = Answers()
        answers["storage status"] = "unlocked"
        let (env, transport, _) = try await liveEnvironment(answers, presence: person.keys)
        let client = LockClient.newPin(env)

        let none = await client.setUp(nil)
        XCTAssertNil(none, "no PIN: nothing to set")
        XCTAssertTrue(transport.calls("storage", "set_pin").isEmpty)

        let set = await client.setUp("135790")
        XCTAssertNil(set)
        XCTAssertEqual(transport.args("storage", "set_pin")["pin"].stringValue, "135790")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppEnvironment.pinChosenKey))
    }
}
