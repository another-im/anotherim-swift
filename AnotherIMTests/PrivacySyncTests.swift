import Foundation
import XCTest
@testable import AnotherIM

/// Whether an account's privacy choices are synced on this device, what its other devices keep, the toast a change
/// on another device brings, and a failed read asked again
@MainActor
final class PrivacySyncTests: XCTestCase {
    private let account = "me@example.org"
    private let other = "other@example.org"

    private func twoAccounts(_ choices: @escaping @Sendable (String) -> Set<String>) async throws -> (AppEnvironment, FakeTransport) {
        try await PrivacyFixture.twoAccounts(account, other, choices)
    }

    // MARK: - Synced on this device, the other devices, the notice, the retry

    func testKeepingItsOwnIsWrittenForItsAccountAndTheStatusSaysWhereTheChoicesAre() async throws {
        let (env, transport) = try await twoAccounts { acc in acc == "other@example.org" ? ["send_idle"] : [] }
        let them = try BareJID(other)
        XCTAssertFalse(env.privacySettings.isLocal(them))
        transport.clear()
        await env.setPrivacyLocal(true, account: them)
        let frame = try XCTUnwrap(transport.last("setting", "set"))
        XCTAssertEqual(frame.args, ["acc": .string(other), "key": "privacy_local", "value": "1"])
        XCTAssertEqual(transport.calls("setting", "privacy_status").map { $0.args["acc"].stringValue }, [other])
        // the read back says what libtacky holds: here still synced
        XCTAssertFalse(env.privacySettings.isLocal(them))
        // a status that says local is shown so, and leaves the values as they are
        var settings = env.privacySettings
        settings.accounts[them] = TackyTypes.PrivacyStatus(fromWire: PrivacyFixture.status(["send_idle"], local: true))
        XCTAssertTrue(settings.isLocal(them))
        XCTAssertTrue(settings.isOn(.shareLastActive, account: them))
        settings.setLocal(false, account: them)
        XCTAssertFalse(settings.isLocal(them))
    }

    func testTheSwitchIsSyncedOnThisDeviceOnWhileNotKeepingItsOwn() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        let them = try BareJID(other)
        let synced = AccountPrivacyScreen.synced(env, account: them)
        XCTAssertTrue(synced.wrappedValue)
        transport.clear()
        synced.wrappedValue = false
        await waitUntil { transport.last("setting", "set")?.args["value"] == "1" }
        XCTAssertEqual(transport.last("setting", "set")?.args, ["acc": .string(other), "key": "privacy_local", "value": "1"])
        transport.clear()
        synced.wrappedValue = true
        await waitUntil { transport.last("setting", "set")?.args["value"] == "0" }
        XCTAssertEqual(transport.last("setting", "set")?.args["key"], "privacy_local")
    }

    func testTheSwitchNamesThisDevice() {
        XCTAssertEqual(DeviceKind.iPhone.syncedTitle, "Synced on this iPhone")
        XCTAssertEqual(DeviceKind.iPad.syncedTitle, "Synced on this iPad")
        XCTAssertEqual(DeviceKind.mac.syncedTitle, "Synced on this Mac")
        XCTAssertEqual(SettingsIcon.synced(.iPad).symbol, "ipad")
    }

    func testTheOnlyLineUnderTheSwitchIsTheOtherDevicesKeepingTheirOwn() throws {
        var settings = AppPrivacySettings()
        let me = try BareJID(account)
        settings.accounts[me] = TackyTypes.PrivacyStatus(fromWire: PrivacyFixture.status([], devices: [["dev": 11, "local": true], ["dev": 22, "local": true]]))
        XCTAssertNil(AccountPrivacyScreen.othersLocal(settings, account: me), "this device's id unknown")
        settings.ownDevices[me] = 22
        XCTAssertEqual(AccountPrivacyScreen.othersLocal(settings, account: me), "1 other device keeps its own")
        settings.ownDevices[me] = 33
        XCTAssertEqual(AccountPrivacyScreen.othersLocal(settings, account: me), "2 other devices keep their own")
        settings.accounts[me] = TackyTypes.PrivacyStatus(fromWire: PrivacyFixture.status([], local: true, devices: [["dev": 33, "local": true]]))
        XCTAssertNil(AccountPrivacyScreen.othersLocal(settings, account: me), "none but this one")
    }

    func testOnlyTheOtherDevicesThatKeepTheirOwnAreCounted() async throws {
        let transport = FakeTransport()
        let me = account
        let devices: [JSONValue] = [["dev": 11, "local": true], ["dev": 22, "local": true], ["dev": 33, "local": false]]
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "account list": [.string(me)]
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "setting privacy_status": PrivacyFixture.status([], devices: devices)
            case "omemo device_id": 11
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        _ = try await env.reloadAccounts()
        await env.reloadPrivacyChoices(of: [try BareJID(me)])
        XCTAssertEqual(env.privacySettings.othersLocal(try BareJID(me)), 1)
        // asked once, not at every read
        await env.reloadPrivacyChoices(of: [try BareJID(me)])
        XCTAssertEqual(transport.calls("omemo", "device_id").count, 1)
    }

    func testAnotherDevicesBurstOfChangesIsSaidOnce() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        for key in ["send_idle", "send_chat_states", "contacts_first"] {
            transport.emit("setting", "Changed", ["acc": .string(other), "key": .string(key), "value": "0", "synced": true, "dev": 1234])
        }
        await waitUntil { await env.privacySyncedNotices == 1 }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(env.privacySyncedNotices, 1)

        // our own write, privacy_local and another key say nothing
        transport.emit("setting", "Changed", ["acc": .string(other), "key": "send_idle", "value": "1"])
        transport.emit("setting", "Changed", ["acc": .string(other), "key": "privacy_local", "value": "0", "synced": true])
        transport.emit("setting", "Changed", ["acc": .string(other), "key": "retract_hint", "value": "0", "synced": true])
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(env.privacySyncedNotices, 1)

        // a later one is said again
        transport.emit("setting", "Changed", ["acc": .string(account), "key": "send_idle", "value": "1", "synced": true])
        await waitUntil { await env.privacySyncedNotices == 2 }
    }

    func testAChangeNotYetSaidWhenTheStoreLocksIsNeverSaid() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        transport.emit("setting", "Changed", ["acc": .string(other), "key": "send_idle", "value": "0", "synced": true])
        transport.emit("storage", "Locked", ["reason": "manual"])
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(env.privacySyncedNotices, 0)

        transport.emit("setting", "Changed", ["acc": .string(account), "key": "send_idle", "value": "1", "synced": true])
        await waitUntil { await env.privacySyncedNotices == 1 }
        XCTAssertEqual(env.privacySyncedAccounts.map(\.rawValue), [account], "the locked burst's account is not named")
    }

    func testTheToastNamesTheAccountsOfABurstWhenThereAreSeveral() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        for acc in [other, account, other] {
            transport.emit("setting", "Changed", ["acc": .string(acc), "key": "send_idle", "value": "0", "synced": true])
        }
        await waitUntil { await env.privacySyncedNotices == 1 }
        XCTAssertEqual(env.privacySyncedAccounts.map(\.rawValue), [other, account])
        XCTAssertEqual(
            PrivacySyncedToast.title(changed: env.privacySyncedAccounts, accountsHere: 2),
            "Privacy settings of other@example.org and me@example.org changed on another device"
        )

        transport.emit("setting", "Changed", ["acc": .string(account), "key": "send_idle", "value": "1", "synced": true])
        await waitUntil { await env.privacySyncedNotices == 2 }
        XCTAssertEqual(env.privacySyncedAccounts.map(\.rawValue), [account])
        XCTAssertEqual(
            PrivacySyncedToast.title(changed: env.privacySyncedAccounts, accountsHere: 2),
            "Privacy settings of me@example.org changed on another device"
        )
    }

    func testTheToastWithOneAccountNamesNone() throws {
        XCTAssertEqual(
            PrivacySyncedToast.title(changed: [try BareJID(account)], accountsHere: 1),
            "Privacy settings changed on another device"
        )
    }

    func testAFailedReadIsAskedAgain() async throws {
        let transport = FakeTransport()
        let me = account
        let tries = Counter()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "storage status": transport.answer(token, "unlocked")
            case "account list": transport.answer(token, [.string(me)])
            case "account get": transport.answer(token, ["jid": frame.args["acc"], "enabled": true])

            case "setting privacy_status":
                if tries.increment() == 1 {
                    transport.fail(token, "TACKY TIMEOUT")
                } else {
                    transport.answer(token, PrivacyFixture.status(["send_idle"]))
                }

            default: transport.answer(token, .null)
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        _ = try await env.reloadAccounts()
        let jid = try BareJID(me)
        await env.reloadPrivacyChoices(of: [jid])
        XCTAssertNil(env.privacySettings.accounts[jid], "a failed read leaves it private")
        XCTAssertFalse(env.privacySettings.isOn(.shareLastActive, account: jid))
        await waitUntil { await env.privacySettings.accounts[jid] != nil }
        XCTAssertTrue(env.privacySettings.isOn(.shareLastActive, account: jid))
    }
}
