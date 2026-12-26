import Foundation
import LocalAuthentication
import SwiftUI
import XCTest
@testable import AnotherIM

/// What the backend answers `storage status` with, changed by the test.
private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var status = "locked"

    var value: String {
        get { lock.withLock { status } }
        set { lock.withLock { status = newValue } }
    }
}

// The lock screen and the store's own state, kept apart (review 2026-09-29,
// H2): a VoIP wake opens the store with the device key alone so the call can
// ring, and that used to switch the root to the main screen -- anyone who
// could call the account removed the PIN gate for the next person to pick
// up the phone.
@MainActor
final class PinGateTests: XCTestCase {
    private func environment(_ status: StatusBox) -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": return .string(status.value)
            case "storage info": return .object(["slots": .array([.string("pin"), .string("device")])])
            case "account list": return .array([])
            default: return .null
            }
        }
        return (AppEnvironment.makeForTesting(transport: transport), transport)
    }

    func testAStoreABackgroundWakeOpenedLeavesTheAppBehindTheLockScreen() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)

        // The wake's unlock, as the backend reports it.
        status.value = "unlocked"
        transport.emit("storage", "Unlocked")
        await settle()
        XCTAssertEqual(env.rootState, .locked)

        // And whatever re-reads the state later keeps it there.
        await env.refreshAppState()
        XCTAssertEqual(env.rootState, .locked)
        XCTAssertFalse(env.pinGatePassed)
    }

    func testComingToTheFrontLocksAgainAStoreOnlyAWakeOpened() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        status.value = "unlocked"
        transport.emit("storage", "Unlocked")
        await settle()
        transport.clear()

        await env.handleScenePhase(.active)
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
        XCTAssertEqual(env.rootState, .locked)
    }

    // A locked store has no log, setting, account or conn module yet: a frame
    // for one of them was a backend bgerror and was lost (run-2.log, the
    // privacy settings and `conn resume` at launch). They wait for the store
    // to open, and go out once it does.
    func testNothingForTheStoresModulesGoesOutBeforeItOpens() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        await env.handleScenePhase(.active)
        XCTAssertEqual(transport.calls("setting", "set").count, 0)
        XCTAssertEqual(transport.calls("conn", "resume").count, 0)
        XCTAssertEqual(transport.calls("conn", "set_active").count, 0)
        XCTAssertEqual(transport.calls("log", "set_level").count, 0)

        status.value = "unlocked"
        await env.refreshAppState()
        XCTAssertEqual(Set(transport.calls("setting", "set").map { $0.args["key"].stringValue }), [
            // The switches the backend keeps are read, not written (`PrivacySwitch`).
            "otr_enabled", "file_transfer_p2p", "attachment_autofetch_max"
        ])
        let values = Dictionary(transport.calls("setting", "set").map { ($0.args["key"].stringValue, $0.args["value"].stringValue) }) { $1 }
        XCTAssertEqual(values["file_transfer_p2p"], "0", "no direct candidate of ours")
        XCTAssertEqual(values["attachment_autofetch_max"], "0", "no direct offer accepted by itself")
        XCTAssertEqual(transport.calls("conn", "resume").count, 1)
        XCTAssertEqual(transport.calls("conn", "set_active").last?.args["active"], .number(1))
        XCTAssertEqual(transport.calls("log", "set_level").count, 1)
    }

    // Review 2026-09-29, M3: a store no PIN opens (restored onto another
    // phone) had no way out; "Forgot PIN?" destroys it and starts over.
    func testForgettingThePinDestroysTheStoreAndStartsOverAtThePinSetup() async throws {
        let status = StatusBox()
        let (env, transport) = environment(status)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.module == "storage", frame.method == "destroy" {
                status.value = "plaintext"
                transport.answer(token, "")
            } else if frame.module == "storage", frame.method == "status" {
                transport.answer(token, .string(status.value))
            } else {
                transport.answer(token, .null)
            }
        }
        let resetError = await env.resetStore()
        XCTAssertNil(resetError)
        XCTAssertEqual(transport.calls("storage", "destroy").count, 1)
        XCTAssertEqual(env.rootState, .setupLock)
    }
}

// MARK: - The two tiers (libtacky 1.0.4)

/// The backend's store as the lock screen sees it, two tiers or one: what
/// `storage status` and `storage info` answer, moved by the requests the
/// app sends the way storage.tcl moves it.
final class TieredStore: @unchecked Sendable {
    private let lock = NSLock()
    private var state: String
    private var isSplit: Bool
    private var mainPinSlot: Bool
    private var pinSlot = true
    private let pin: String?

    /// `pin`: the PIN the store takes; nil takes any.
    init(status: String, split: Bool, mainPinSlot: Bool = true, pin: String? = nil) {
        state = status
        isSplit = split
        self.mainPinSlot = mainPinSlot
        self.pin = pin
    }

    /// The backend's refusal of a request, as storage.tcl words it: an
    /// unlock with a PIN the store does not take is "incorrect pin", from
    /// `call` too, whatever K2 beside it would open, and the state stays.
    func refusal(_ frame: FakeTransport.SentFrame) -> String? {
        guard "\(frame.module) \(frame.method)" == "storage unlock", let pin,
              !frame.args["pin"].isNull, frame.args["pin"].stringValue != pin
        else { return nil }
        return "incorrect pin"
    }

    var status: String { lock.withLock { state } }
    var split: Bool { lock.withLock { isSplit } }

    func reply(_ frame: FakeTransport.SentFrame) -> JSONValue? {
        lock.withLock {
            switch "\(frame.module) \(frame.method)" {
            case "storage status":
                return .string(state)

            case "storage info":
                var info: TackyArgs = [
                    "slots": .array((pinSlot ? ["pin", "device"] : ["device"]).map { .string($0) }),
                    "hardware": .array(pinSlot ? [.string("pin")] : []),
                    "tier": .string(state == "call" ? "call" : state == "unlocked" ? "main" : "none")
                ]
                if isSplit {
                    info["split"] = .bool(true)
                    info["mainSlots"] = .array((mainPinSlot ? ["pin", "device"] : ["device"]).map { .string($0) })
                    info["mainHardware"] = info["mainSlots"]
                }
                // An unsplit store from before 1.0.4 says nothing of tiers.
                return .object(info)

            case "storage unlock":
                let args = frame.args
                let main = !args["mainKey"].isNull || (!args["pin"].isNull && !args["mainDeviceKey"].isNull)
                state = !isSplit || main ? "unlocked" : "call"
                return .string("")

            case "storage split":
                isSplit = true
                return .string("")

            case "storage lock":
                state = "locked"
                return .string("")

            case "storage encrypt":
                state = "unlocked"
                pinSlot = !frame.args["pin"].isNull
                mainPinSlot = pinSlot
                return .string("")

            case "storage close_main":
                if frame.args["cancel"].boolValue { return .object(["closed": .bool(false)]) }
                state = "call"
                return .object(["closed": .bool(true), "pending": .string("")])

            case "storage clear_pin":
                pinSlot = false
                mainPinSlot = false
                return .string("")

            case "account list":
                return .array([])

            default:
                return .null
            }
        }
    }
}

/// K2 in memory, and the prompts the person was shown.
@MainActor
final class FakePresence {
    var key: Data?
    var available = true
    var refusal: Error?
    /// The device will not make the key (the simulator with a passcode).
    var cannotMake = false
    private(set) var prompts: [LAPolicy] = []

    var keys: PresenceKeys {
        PresenceKeys(
            isAvailable: { self.available },
            isHardwareBacked: { false },
            authenticate: { _, policy, _ in
                self.prompts.append(policy)
                if let refusal = self.refusal { throw refusal }
            },
            load: { _ in self.key },
            loadOrCreate: { _ in
                if let key = self.key { return key }
                if self.cannotMake { throw CocoaError(.userCancelled) }
                let made = Data(repeating: 0xA2, count: 32)
                self.key = made
                return made
            },
            reset: { self.key = nil }
        )
    }
}

/// The two-tier store's gate: a wake opens the call tier with K1 alone, the
/// person opens the main tier with the PIN and K2 (one sheet) or K2 alone
/// (Face ID), an unsplit store is split on the person's first unlock and
/// never on a wake.
@MainActor
final class TieredPinGateTests: XCTestCase {
    private var deviceKey = Data()

    override func setUp() async throws {
        try await super.setUp()
        AppDeviceKey.reset()
        deviceKey = try AppDeviceKey.loadOrCreate()
    }

    override func tearDown() async throws {
        AppDeviceKey.reset()
        try await super.tearDown()
    }

    func environment(_ store: TieredStore, _ presence: FakePresence) -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if let refusal = store.refusal(frame) {
                transport.fail(token, refusal)
            } else if let data = store.reply(frame) {
                transport.answer(token, data)
            }
        }
        return (AppEnvironment.makeForTesting(transport: transport, presence: presence.keys), transport)
    }

    /// the lock screen's task is cancelled as the screen goes, in the middle of the unlock
    func testTheSettingsAreReadThoughTheLockScreenThatAskedIsGone() async {
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(TieredStore(status: "locked", split: false), presence)
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            if frame.module == "setting", frame.method == "get_many", let token = frame.token {
                transport?.answer(token, ["link_previews": "never"])
            } else {
                answer?(frame)
            }
        }
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)
        XCTAssertNotEqual(env.privacySettings.linkPreviews, .never)

        let asking = Task { await env.unlockWithDevice() }
        let screen = env.$rootState.dropFirst().sink { if $0 != .locked { asking.cancel() } }
        _ = await asking.value
        XCTAssertTrue(asking.isCancelled)
        XCTAssertNotEqual(env.rootState, .locked)
        XCTAssertEqual(env.privacySettings.linkPreviews, .never)
        screen.cancel()
    }

    private func base64(_ data: Data) -> JSONValue {
        .string(data.base64EncodedString())
    }

    func testAVoIPWakeOpensTheCallTierOnlyAndTheAppStaysLocked() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)

        let answered = await env.unlockToAnswer()
        XCTAssertTrue(answered)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["key": base64(deviceKey)], "K1 alone")
        XCTAssertEqual(store.status, "call")
        XCTAssertTrue(presence.prompts.isEmpty, "nobody is asked on a wake")

        transport.emit("storage", "Unlocked", ["tier": "call"])
        await settle()
        await env.refreshAppState()
        XCTAssertEqual(env.storageStatus, .call)
        XCTAssertTrue(env.isStoreOpen, "accounts.db is open for the call")
        XCTAssertEqual(env.rootState, .locked)
        XCTAssertFalse(env.pinGatePassed)
    }

    func testABackgroundWakeNeverSplitsAnUnsplitStore() async throws {
        let store = TieredStore(status: "locked", split: false)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockToAnswer()
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["key": base64(deviceKey)])
        XCTAssertEqual(transport.calls("storage", "split").count, 0)
        XCTAssertTrue(presence.prompts.isEmpty)
        await env.refreshAppState()
        XCTAssertEqual(env.rootState, .locked)
    }

    func testAPinUnlockSendsK2ForBothMainSlotsAndDoesNotSplitASplitStore() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let result = await env.unlock(pin: "135790")
        XCTAssertEqual(result, .opened)
        XCTAssertEqual(presence.prompts, [.deviceOwnerAuthentication], "one sheet, Face ID with the passcode as fallback")
        XCTAssertEqual(transport.last("storage", "unlock")?.args, [
            "pin": "135790",
            "deviceKey": base64(deviceKey),
            "mainDeviceKey": base64(Data(repeating: 0x42, count: 32)),
            "mainKey": base64(Data(repeating: 0x42, count: 32))
        ])
        XCTAssertEqual(transport.calls("storage", "split").count, 0)
        XCTAssertEqual(store.status, "unlocked")
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertNotEqual(env.rootState, .locked)
    }

    func testAnUnsplitStoreIsSplitAfterThePersonsPinUnlock() async throws {
        let store = TieredStore(status: "locked", split: false)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        var splitting = false
        let result = await env.unlock(pin: "135790", onSplitting: { splitting = true })
        XCTAssertEqual(result, .opened)
        XCTAssertTrue(splitting, "the PIN screen is told")
        let made = try XCTUnwrap(presence.key, "K2 is made for the split")
        let split = try XCTUnwrap(transport.last("storage", "split"))
        XCTAssertEqual(split.args, [
            "pin": "135790",
            "deviceKey": base64(deviceKey),
            "mainKey": base64(made),
            "mainDeviceKey": base64(made)
        ])
        let order = transport.sentMethods.filter { $0 == "storage unlock" || $0 == "storage split" }
        XCTAssertEqual(order, ["storage unlock", "storage split"], "the split runs on the open store")
        XCTAssertTrue(store.split)
    }

    func testAPhoneWithNoPasscodeKeepsItsStoreOneTier() async throws {
        let store = TieredStore(status: "locked", split: false)
        let presence = FakePresence()
        presence.available = false
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let result = await env.unlock(pin: "135790")
        XCTAssertEqual(result, .opened)
        XCTAssertTrue(presence.prompts.isEmpty)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["pin": "135790", "deviceKey": base64(deviceKey)])
        XCTAssertEqual(transport.calls("storage", "split").count, 0)
    }

    func testACancelledSheetSendsNothingAndIsNoPinMiss() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        presence.refusal = LAError(.userCancel)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let result = await env.unlock(pin: "135790")
        XCTAssertEqual(result, .notPresent(""))
        XCTAssertEqual(transport.calls("storage", "unlock").count, 0)
        XCTAssertFalse(env.pinGatePassed)
    }

    // The person unlocks while a call answered on the lock screen is on:
    // the main tier opens beside it, nothing is locked first (which would
    // drop the call), and "A call is on" is no longer the answer.
    func testABiometricUnlockFromCallSendsBothDeviceKeysAndNoLock() async throws {
        let store = TieredStore(status: "call", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)
        transport.clear()

        let error = await env.unlockWithDevice()
        XCTAssertNil(error)
        // The system's sheet: Face ID or Touch ID, the passcode behind them.
        XCTAssertEqual(presence.prompts, [.deviceOwnerAuthentication])
        XCTAssertEqual(transport.last("storage", "unlock")?.args, [
            "key": base64(deviceKey),
            "mainKey": base64(Data(repeating: 0x42, count: 32))
        ])
        XCTAssertEqual(transport.calls("storage", "lock").count, 0)
        XCTAssertEqual(transport.calls("storage", "split").count, 0)
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(transport.calls("setting", "set").count, 3, "the full sessions get the settings too")
    }

    // The PIN slot is bound to the device key; with that key gone (a
    // restore, a wiped Keychain) no PIN opens the store, and the backend's
    // refusal used to read as "Wrong PIN" and count as a miss.
    func testAPinBoundToADeviceKeyThatIsGoneIsNoMissAndSendsNothing() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        AppDeviceKey.reset()
        transport.clear()

        guard case .notPresent(let text) = await env.unlock(pin: "135790") else {
            return XCTFail("a lost device key is not a wrong PIN")
        }
        XCTAssertFalse(text.isEmpty)
        XCTAssertEqual(transport.calls("storage", "unlock").count, 0)
        XCTAssertEqual(env.rootState, .locked)
    }

    func testABiometricUnlockSplitsAnUnsplitStoreWithK2Alone() async throws {
        let store = TieredStore(status: "locked", split: false)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let error = await env.unlockWithDevice()
        XCTAssertNil(error)
        let made = try XCTUnwrap(presence.key)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["key": base64(deviceKey), "mainKey": base64(made)])
        XCTAssertEqual(transport.last("storage", "split")?.args, ["mainKey": base64(made)])
    }

    // A store a biometric unlock split has no main PIN slot yet: from `call`
    // the PIN still goes with K1 and K2, and no lock before it, so libtacky
    // checks it against the call tier's keyring and adds the main PIN slot
    // (review of 2026-10-20: K2 alone used to be sent, and any PIN opened).
    func testAPinUnlockFromCallWithNoMainPinSlotSendsThePinAndNoLock() async throws {
        let store = TieredStore(status: "call", split: true, mainPinSlot: false)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        transport.clear()

        let result = await env.unlock(pin: "135790")
        XCTAssertEqual(result, .opened)
        XCTAssertEqual(transport.calls("storage", "lock").count, 0)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, [
            "pin": "135790",
            "deviceKey": base64(deviceKey),
            "mainDeviceKey": base64(Data(repeating: 0x42, count: 32)),
            "mainKey": base64(Data(repeating: 0x42, count: 32))
        ])
    }

    // The PIN libtacky refuses from `call` ("incorrect pin", the store left
    // in `call`) is a refusal the PIN screen counts as a miss, not an open.
    func testAWrongPinFromCallIsRefusedThoughK2WouldOpen() async throws {
        let store = TieredStore(status: "call", split: true, mainPinSlot: false, pin: "135790")
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, _) = environment(store, presence)
        await env.bootstrap()

        let result = await env.unlock(pin: "999999")
        XCTAssertEqual(result, .refused("incorrect pin"))
        XCTAssertEqual(store.status, "call")
        XCTAssertFalse(env.pinGatePassed)
    }

    func testTheCallTierAWakeOpenedIsLockedAgainWhenTheAppComesToTheFront() async throws {
        let store = TieredStore(status: "call", split: true)
        let (env, transport) = environment(store, FakePresence())
        await env.bootstrap()
        transport.clear()

        await env.handleScenePhase(.active)
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
        XCTAssertEqual(env.rootState, .locked)
    }
}

// MARK: - Setting up the passcode and leaving the app

extension TieredPinGateTests {
    func testThePinSetupSplitsTheNewStoreAndBindsBothTiers() async throws {
        let store = TieredStore(status: "plaintext", split: false)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .setupLock)

        let error = await env.setupDeviceLock()
        XCTAssertNil(error)
        let made = try XCTUnwrap(presence.key)
        XCTAssertEqual(presence.prompts, [.deviceOwnerAuthentication])
        // No PIN: the device key is the store's only slot, K2 the main tier's.
        let order = transport.sentMethods.filter { $0.hasPrefix("storage ") && $0 != "storage status" && $0 != "storage info" }
        XCTAssertEqual(order, ["storage encrypt", "storage split", "storage set_autolock"])
        XCTAssertEqual(transport.last("storage", "encrypt")?.args, ["key": base64(deviceKey)])
        XCTAssertEqual(transport.last("storage", "split")?.args, ["mainKey": base64(made)])
    }

    // The person confirmed, but the device would not make K2: the store is
    // set up in one tier, as at the unlock of an unsplit store, where it
    // used to fail the setup and leave no way in.
    func testAPresenceKeyTheDeviceWillNotMakeLeavesTheNewStoreOneTier() async throws {
        let store = TieredStore(status: "plaintext", split: false)
        let presence = FakePresence()
        presence.cannotMake = true
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let error = await env.setupDeviceLock()
        XCTAssertNil(error)
        let order = transport.sentMethods.filter { $0.hasPrefix("storage ") && $0 != "storage status" && $0 != "storage info" }
        XCTAssertEqual(order, ["storage encrypt", "storage set_autolock"])
        XCTAssertTrue(env.pinGatePassed)
    }

    // A plaintext store is one before its PIN: a fresh install, or what
    // `storage destroy` leaves, where libtacky has not built the log,
    // setting and account modules again (a frame for them was a bgerror).
    // Nothing goes to them then; the PIN setup opens the store, and the
    // settings go out there, where they were missed until the next start.
    func testNothingGoesToAPlaintextStoreAndTheSetupSendsTheSettings() async throws {
        let store = TieredStore(status: "plaintext", split: false)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        await env.handleScenePhase(.active)
        XCTAssertEqual(env.rootState, .setupLock)
        XCTAssertEqual(transport.calls("setting", "set").count, 0)
        XCTAssertEqual(transport.calls("log", "set_level").count, 0)
        XCTAssertEqual(transport.calls("conn", "resume").count, 0)

        let error = await env.setupDeviceLock()
        XCTAssertNil(error)
        XCTAssertEqual(transport.calls("setting", "set").count, 3)
    }

    // The passcode sheet sends the app inactive and back; the "back to the
    // front" relock is for a store a wake opened, and it locked the store
    // the setup had just encrypted, before its split.
    func testComingBackFromThePasscodeSheetDoesNotLockTheStoreBeingSetUp() async throws {
        let store = TieredStore(status: "plaintext", split: false)
        let presence = FakePresence()
        let (env, transport) = environment(store, presence)
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.module == "storage", frame.method == "split", let token = frame.token else {
                answer?(frame)
                return
            }
            Task { @MainActor in
                await env.handleScenePhase(.active)
                transport?.answer(token, "")
            }
        }
        await env.bootstrap()

        let error = await env.setupDeviceLock()
        XCTAssertNil(error)
        XCTAssertEqual(transport.calls("storage", "lock").count, 0)
        XCTAssertEqual(store.status, "unlocked")
    }

    // The app has no PIN any more: a store set up with one loses it at the
    // person's first unlock with the phone's lock, its device slots opening
    // everything without it.
    func testADeviceUnlockRemovesAPinFromBefore() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let error = await env.unlockWithDevice()
        XCTAssertNil(error)
        XCTAssertEqual(transport.calls("storage", "clear_pin").count, 1)
        XCTAssertEqual(transport.calls("storage", "set_device_key").count, 0)

        // Locked again, nothing is left to remove.
        transport.clear()
        _ = try await env.xmppRuntime().api.storageLock()
        let again = await env.unlockWithDevice()
        XCTAssertNil(again)
        XCTAssertEqual(transport.calls("storage", "clear_pin").count, 0)
    }

    // A cancelled sheet at the first start writes nothing: the store stays
    // plaintext for the next try, and the screen says nothing.
    func testACancelledSheetAtTheSetupWritesNothing() async throws {
        let store = TieredStore(status: "plaintext", split: false)
        let presence = FakePresence()
        presence.refusal = LAError(.userCancel)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let error = await env.setupDeviceLock()
        XCTAssertEqual(error, "")
        XCTAssertEqual(transport.calls("storage", "encrypt").count, 0)
        XCTAssertEqual(store.status, "plaintext")
        XCTAssertFalse(env.pinGatePassed)
    }

    // A phone with no passcode has nobody to ask: the store is set up one
    // tier under the device key, and opens with it, no sheet either time.
    func testAPhoneWithNoPasscodeSetsUpAndOpensWithoutASheet() async throws {
        let store = TieredStore(status: "plaintext", split: false)
        let presence = FakePresence()
        presence.available = false
        let (env, transport) = environment(store, presence)
        await env.bootstrap()

        let error = await env.setupDeviceLock()
        XCTAssertNil(error)
        XCTAssertEqual(transport.calls("storage", "split").count, 0)

        _ = try await env.xmppRuntime().api.storageLock()
        let opened = await env.unlockWithDevice()
        XCTAssertNil(opened)
        XCTAssertEqual(presence.prompts, [])
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["key": base64(deviceKey)])
    }

    // As on Android: the messages close while nobody can look at them (the
    // phone locked, the app away) and open again without a prompt when the
    // person comes back to the still-running app.
    func testTheMessagesCloseWhileAwayAndOpenAgainWithoutAPrompt() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        let mainKey = Data(repeating: 0x42, count: 32)
        presence.key = mainKey
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        let opened = await env.unlockWithDevice()
        XCTAssertNil(opened)
        XCTAssertTrue(env.mainKeyHold.isHeld)

        await env.closeMainWhileAway()
        XCTAssertEqual(transport.calls("storage", "close_main").count, 1)
        XCTAssertEqual(store.status, "call")
        XCTAssertTrue(env.pinGatePassed, "the person is not sent back to the lock screen")
        let before = env.clientScopeRevision
        let rootBefore = env.rootState
        await env.refreshAppState()
        XCTAssertEqual(env.rootState, rootBefore, "the screens stay as they were")

        transport.clear()
        await env.reopenAfterAway()
        XCTAssertEqual(env.rootState, rootBefore)
        XCTAssertEqual(env.clientScopeRevision, before, "nothing is rebuilt: the open chat stays open")
        XCTAssertEqual(presence.prompts, [.deviceOwnerAuthentication], "no second sheet")
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["mainKey": base64(mainKey)])
        XCTAssertEqual(store.status, "unlocked")
        XCTAssertTrue(env.pinGatePassed)
    }

    // Lock now (and the auto-lock) lets the held key go: nothing closes
    // "while away" any more, and the next opening asks the person.
    func testLockNowLetsTheHeldKeyGo() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()

        await env.lock()
        XCTAssertFalse(env.mainKeyHold.isHeld)
        await env.closeMainWhileAway()
        XCTAssertEqual(transport.calls("storage", "close_main").count, 0)
        XCTAssertEqual(env.rootState, .locked)
    }

    // Where the hold gives nothing back, coming back shows the lock screen.
    func testAReopenWithNothingHeldGoesToTheLockScreen() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.closeMainWhileAway()
        env.mainKeyHold.drop()

        transport.clear()
        await env.reopenAfterAway()
        XCTAssertEqual(transport.calls("storage", "unlock").count, 0)
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertEqual(env.rootState, .locked)
    }
}

// MARK: - The accounts suspended again after a call

// a tester's log (build 780ad71d): a call that came while the app was away woke the accounts, and once it was over
// nothing suspended them; ios froze the app with the session up, the server sent the next call into that socket and
// no push, and the phone did not ring
extension TieredPinGateTests {
    /// past the gate, the store open and the app away, as when a push rang it
    private func openAway() async -> (AppEnvironment, FakeTransport) {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        env.afterCallSuspendGrace = .zero
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        XCTAssertTrue(env.pinGatePassed)
        await env.refreshAppState()
        transport.clear()
        return (env, transport)
    }

    func testACallOverWhileAwaySuspendsTheAccountsOnceAfterSayingWeAreNotOnScreen() async throws {
        let (env, transport) = await openAway()
        let calls = try XCTUnwrap(env.calls)
        await calls.onCallOver?()
        await calls.onCallOver?()
        await waitUntil { transport.calls("conn", "suspend").count == 1 }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.calls("conn", "suspend").count, 1)
        let order = transport.sent.map { "\($0.module) \($0.method)" }
        let inactive = try XCTUnwrap(order.firstIndex(of: "conn set_active"))
        XCTAssertLessThan(inactive, try XCTUnwrap(order.firstIndex(of: "conn suspend")))
        XCTAssertEqual(transport.last("conn", "set_active")?.args["active"], .number(0))
    }

    func testACallOverWithTheAppInFrontLeavesTheAccountsUp() async throws {
        let (env, transport) = await openAway()
        await env.handleScenePhase(.active)
        transport.clear()
        await env.calls?.onCallOver?()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.calls("conn", "suspend").count, 0)
    }

    func testTheAccountsWaitForTheLastCallToBeOver() async throws {
        let (env, transport) = await openAway()
        let calls = try XCTUnwrap(env.calls)
        calls.beginGroupCall()
        await calls.onCallOver?()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.calls("conn", "suspend").count, 0, "another call is still on")
        calls.endGroupCall()
        await calls.onCallOver?()
        await waitUntil { transport.calls("conn", "suspend").count == 1 }
    }
}
