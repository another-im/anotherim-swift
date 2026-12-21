import Foundation
import XCTest
@testable import AnotherIM

/// Each account's privacy choices (libtacky 1.4.0, libtacky#88; anotherim-js
/// state/privacy-choices.ts): read from `setting privacy_status`, written
/// with `-acc`, read again on `setting Changed` and at a sign-in, and each
/// consumer taking its account's value.
@MainActor
final class PrivacyChoicesTests: XCTestCase {
    private let account = "me@example.org"
    private let other = "other@example.org"

    /// `setting privacy_status`'s answer with `on` keys on and the rest off.
    nonisolated private static func status(_ on: Set<String>, local: Bool = false, devices: [JSONValue] = []) -> JSONValue {
        let keys = ["messages_from_strangers", "calls_from_strangers", "contacts_first", "send_chat_markers", "room_markers_public", "send_chat_states", "send_idle"]
        var values: [String: JSONValue] = [:]
        var sources: [String: JSONValue] = [:]
        for key in keys {
            values[key] = .bool(on.contains(key))
            sources[key] = "account"
        }
        return ["joined": true, "local": .bool(local), "devices": .array(devices), "values": .object(values), "sources": .object(sources)]
    }

    /// An open store with two accounts whose choices `choices` answers, read as the store opens.
    private func twoAccounts(_ choices: @escaping @Sendable (String) -> Set<String>) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let accounts = [account, other]
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "account list": .array(accounts.map { .string($0) })
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "setting privacy_status": Self.status(choices(frame.args["acc"].stringValue))
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        _ = try await env.reloadAccounts()
        await env.reloadPrivacyChoices(of: env.accounts.map(\.bareJID))
        return (env, transport)
    }

    func testEachAccountsChoicesAreItsOwn() async throws {
        let (env, transport) = try await twoAccounts { acc in
            acc == "me@example.org" ? ["messages_from_strangers", "send_chat_markers"] : ["calls_from_strangers", "send_idle", "contacts_first"]
        }
        let me = try BareJID(account)
        let them = try BareJID(other)
        XCTAssertEqual(Set(transport.calls("setting", "privacy_status").map { $0.args["acc"].stringValue }), [account, other])
        XCTAssertTrue(env.privacySettings.isOn(.messagesFromStrangers, account: me))
        XCTAssertFalse(env.privacySettings.isOn(.messagesFromStrangers, account: them))
        XCTAssertTrue(env.privacySettings.isOn(.sendChatMarkers, account: me))
        XCTAssertFalse(env.privacySettings.isOn(.sendChatMarkers, account: them))
        XCTAssertFalse(env.privacySettings.isOn(.shareLastActive, account: me))
        XCTAssertTrue(env.privacySettings.isOn(.shareLastActive, account: them))
        XCTAssertFalse(env.privacySettings.isOn(.contactsFirst, account: me))
        XCTAssertTrue(env.privacySettings.isOn(.contactsFirst, account: them))
        XCTAssertEqual(env.privacySettings.callsFromStrangers, [account: false, other: true])
        // the call tier hears each account's word, and keeps it for a push before the next read
        XCTAssertEqual(env.calls?.callers.callsFromStrangers[account], false)
        XCTAssertEqual(env.calls?.callers.callsFromStrangers[other], true)
        // read, never written over at the store's opening
        XCTAssertTrue(transport.calls("setting", "set").filter { PrivacyChoice(rawValue: $0.args["key"].stringValue) != nil }.isEmpty)
    }

    func testAnAccountNotReadIsPrivate() throws {
        let settings = AppPrivacySettings()
        let me = try BareJID(account)
        for choice in PrivacyChoice.allCases {
            XCTAssertEqual(settings.isOn(choice, account: me), choice == .contactsFirst, "\(choice)")
        }
    }

    func testAChoiceIsWrittenForItsAccountAndReadBack() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        let them = try BareJID(other)
        transport.clear()
        await env.setPrivacyChoice(.messagesFromStrangers, on: true, account: them)
        let frame = try XCTUnwrap(transport.last("setting", "set"))
        XCTAssertNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": .string(other), "key": "messages_from_strangers", "value": "1"])
        // the read back is the account's alone
        XCTAssertEqual(transport.calls("setting", "privacy_status").map { $0.args["acc"].stringValue }, [other])
        // what the backend said after the write stands: here it still says off
        XCTAssertFalse(env.privacySettings.isOn(.messagesFromStrangers, account: them))

        for (choice, key) in [(PrivacyChoice.contactsFirst, "contacts_first"), (.shareLastActive, "send_idle"), (.roomMarkersPublic, "room_markers_public")] {
            await env.setPrivacyChoice(choice, on: false, account: them)
            XCTAssertEqual(transport.last("setting", "set")?.args, ["acc": .string(other), "key": .string(key), "value": "0"])
        }
    }

    func testAChoiceIsShownAtOnce() throws {
        var settings = AppPrivacySettings()
        let me = try BareJID(account)
        settings.set(.sendChatStates, on: false, account: me)
        XCTAssertNil(settings.accounts[me], "one never read stays private, not half read")
        settings.accounts[me] = TackyTypes.PrivacyStatus(fromWire: Self.status(["contacts_first"]))
        settings.set(.sendChatStates, on: true, account: me)
        XCTAssertTrue(settings.isOn(.sendChatStates, account: me))
        XCTAssertFalse(settings.isOn(.sendChatMarkers, account: me))
    }

    func testAnotherDevicesChangeRereadsThatAccountAlone() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        transport.clear()
        transport.emit("setting", "Changed", ["acc": .string(other), "key": "send_idle", "value": "1", "synced": true, "dev": 1234])
        await waitUntil { transport.calls("setting", "privacy_status").count == 1 }
        XCTAssertEqual(transport.last("setting", "privacy_status")?.args["acc"].stringValue, other)

        // without an account, an installation write that set every account's
        transport.clear()
        transport.emit("setting", "Changed", ["key": "contacts_first", "value": "1"])
        await waitUntil { transport.calls("setting", "privacy_status").count == 2 }
        XCTAssertEqual(Set(transport.calls("setting", "privacy_status").map { $0.args["acc"].stringValue }), [account, other])

        // privacy_local moves the values too; another key does not
        transport.clear()
        transport.emit("setting", "Changed", ["acc": .string(account), "key": "privacy_local", "value": "0"])
        transport.emit("setting", "Changed", ["acc": .string(account), "key": "retract_hint", "value": "0"])
        await waitUntil { transport.calls("setting", "privacy_status").count == 1 }
        await settle()
        XCTAssertEqual(transport.calls("setting", "privacy_status").count, 1)
        // the events go to it while it lives
        _ = env
    }

    func testASignInRereadsItsAccount() async throws {
        let (env, transport) = try await twoAccounts { _ in [] }
        transport.clear()
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await waitUntil { transport.calls("setting", "privacy_status").count == 1 }
        XCTAssertEqual(transport.last("setting", "privacy_status")?.args["acc"].stringValue, account)
        // the events go to it while it lives
        _ = env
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
        settings.accounts[them] = TackyTypes.PrivacyStatus(fromWire: Self.status(["send_idle"], local: true))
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
        settings.accounts[me] = TackyTypes.PrivacyStatus(fromWire: Self.status([], devices: [["dev": 11, "local": true], ["dev": 22, "local": true]]))
        XCTAssertNil(AccountPrivacyScreen.othersLocal(settings, account: me), "this device's id unknown")
        settings.ownDevices[me] = 22
        XCTAssertEqual(AccountPrivacyScreen.othersLocal(settings, account: me), "1 other device keeps its own")
        settings.ownDevices[me] = 33
        XCTAssertEqual(AccountPrivacyScreen.othersLocal(settings, account: me), "2 other devices keep their own")
        settings.accounts[me] = TackyTypes.PrivacyStatus(fromWire: Self.status([], local: true, devices: [["dev": 33, "local": true]]))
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
            case "setting privacy_status": Self.status([], devices: devices)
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
                    transport.answer(token, Self.status(["send_idle"]))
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

    // MARK: - Consumers

    func testTheIdleStampGoesOnlyToAccountsThatShareIt() async throws {
        let (env, transport) = try await twoAccounts { acc in acc == "other@example.org" ? ["send_idle"] : [] }
        await IdleReport().wentAway(env, at: .now)
        XCTAssertEqual(transport.calls("presence", "set_idle").map { $0.args["acc"].stringValue }, [other])
    }

    // MARK: - Routes

    func testPrivacysFirstSectionIsAccountPrivacyAndBlockedContactsWhateverTheAccounts() {
        XCTAssertEqual(PrivacySettingsScreen.accountRows, [.privacy, .blocked])
        XCTAssertEqual(PrivacySettingsScreen.accountRows.map(\.title), ["Account privacy", "Blocked contacts"])
    }

    func testTheAccountsListOpensTheAccountsPrivacyOrItsBlockedList() throws {
        let jid = try BareJID(account)
        XCTAssertEqual(PrivacyAccountsScreen.Destination.privacy.page(of: jid), .accountPrivacy(jid))
        XCTAssertEqual(PrivacyAccountsScreen.Destination.blocked.page(of: jid), .blockedContacts(jid))
    }

    func testTheBlockedListsAccountsAreTheEnabledOnes() {
        XCTAssertTrue(PrivacyAccountsScreen.Destination.privacy.lists(enabled: false))
        XCTAssertTrue(PrivacyAccountsScreen.Destination.blocked.lists(enabled: true))
        XCTAssertFalse(PrivacyAccountsScreen.Destination.blocked.lists(enabled: false))
    }

    func testTheAccountPagesContactsAndNetworksAreNetworksPrivacyBlocked() {
        XCTAssertEqual(AccountSettingsScreen.contactsRows, [.networks, .privacy, .blocked])
    }

    // MARK: - A chat opened before its account is read

    /// a chat with one read message of ours, its peer a reader; `privacy_status` answers once `read`
    nonisolated private static func chatAnswers(read: Bool) -> @Sendable (FakeTransport.SentFrame) -> JSONValue? {
        let sent: Int64 = 1_780_000_000_000_000
        return { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "account list": ["me@example.org"]
            case "account get": ["jid": frame.args["acc"], "enabled": true]
            case "setting privacy_status": read ? status(["send_chat_markers"]) : .null

            case "message history":
                [[
                    "timestamp": .number(Double(sent)), "id": "r1", "is_outgoing": true, "jid": "ann@example.org", "from_jid": "me@example.org",
                    "server_status": "sent", "remote_status": "read", "content": ["type": "text", "body": "hi"]
                ]]

            case "message readers":
                [["reader": "jid:ann@example.org", "nick": "", "real_jid": "ann@example.org", "timestamp": .number(Double(sent + 1)), "read_at": 0]]

            case "blocking list", "chatlist get", "roster get": []
            default: .null
            }
        }
    }

    func testAChatOpenedBeforeItsAccountIsReadShowsItsReadersOnceItIs() async throws {
        let transport = FakeTransport()
        transport.answerRequests(Self.chatAnswers(read: false))
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        _ = try await env.reloadAccounts()
        let owner = try BareJID(account)
        let model = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID("ann@example.org"))
        addTeardownBlock { await MainActor.run { model.stop() } }
        let readBy = { model.markedItems.compactMap { item -> ChatReadBy? in
            if case .message(let container) = item { return container.config.readBy } else { return nil }
        } }
        await model.start()
        await waitUntil { await MainActor.run { model.messages.count == 1 && model.readers.readers?.count == 1 } }
        XCTAssertEqual(readBy(), [.none], "not read yet: the private value, no readers")

        transport.answerRequests(Self.chatAnswers(read: true))
        await env.reloadPrivacyChoices(of: [owner])
        XCTAssertTrue(env.privacySettings.isOn(.sendChatMarkers, account: owner))
        XCTAssertEqual(readBy().map(\.count), [1], "the account's value, not the one taken at the open")
    }
}

// MARK: - Not synced yet
/// a choice written while the account is not connected, said until it connects; never while this device keeps its own
extension PrivacyChoicesTests {
    /// one account, `local` or not, whose `privacy_unsynced` reads as last written
    func oneAccount(local: Bool = false) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let me = account
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "storage status": transport.answer(token, "unlocked")
            case "account list": transport.answer(token, [.string(me)])
            case "account get": transport.answer(token, ["jid": frame.args["acc"], "enabled": true])
            case "setting privacy_status": transport.answer(token, Self.status([], local: local))

            case "setting get":
                let written = transport.calls("setting", "set").last { $0.args["key"] == frame.args["key"] && $0.args["acc"] == frame.args["acc"] }
                transport.answer(token, .string(written?.args["value"].stringValue ?? ""))

            default: transport.answer(token, .null)
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        _ = try await env.reloadAccounts()
        let jid = try BareJID(me)
        await env.reloadPrivacyChoices(of: [jid])
        return (env, transport)
    }

    func unsyncedWrites(_ transport: FakeTransport) -> [String] {
        transport.calls("setting", "set").filter { $0.args["key"] == "privacy_unsynced" }.map { $0.args["value"].stringValue }
    }

    func testAChoiceWrittenWhileNotConnectedIsNotSyncedYetUntilTheAccountConnects() async throws {
        let (env, transport) = try await oneAccount()
        let me = try BareJID(account)
        XCTAssertFalse(env.privacySettings.isUnsynced(me))
        XCTAssertNil(AccountPrivacyScreen.note(env.privacySettings, account: me))
        await env.setPrivacyChoice(.sendChatStates, on: true, account: me)
        XCTAssertEqual(unsyncedWrites(transport), ["1"], "kept with the account, so a relaunch still says it")
        XCTAssertTrue(env.privacySettings.isUnsynced(me))
        XCTAssertEqual(AccountPrivacyScreen.note(env.privacySettings, account: me), "Not synced yet")
        // a second choice marks nothing new
        await env.setPrivacyChoice(.shareLastActive, on: true, account: me)
        XCTAssertEqual(unsyncedWrites(transport), ["1"])

        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await waitUntil { await !env.privacySettings.isUnsynced(me) }
        XCTAssertEqual(unsyncedWrites(transport), ["1", ""])
        XCTAssertNil(AccountPrivacyScreen.note(env.privacySettings, account: me))
    }

    func testAMarkLeftFromBeforeARelaunchIsReadBack() async throws {
        let (env, transport) = try await oneAccount()
        let me = try BareJID(account)
        await env.setPrivacyChoice(.sendChatStates, on: true, account: me)
        let again = AppEnvironment.makeForTesting(transport: transport)
        await again.bootstrap()
        _ = try await again.reloadAccounts()
        await again.reloadPrivacyChoices(of: [me])
        XCTAssertTrue(again.privacySettings.isUnsynced(me))
        _ = env
    }

    func testAChoiceWrittenWhileConnectedIsNotMarked() async throws {
        let (env, transport) = try await oneAccount()
        let me = try BareJID(account)
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await waitUntil { transport.calls("setting", "privacy_status").count >= 2 }
        await settle()
        await env.setPrivacyChoice(.sendChatStates, on: true, account: me)
        XCTAssertTrue(unsyncedWrites(transport).isEmpty)
        XCTAssertFalse(env.privacySettings.isUnsynced(me))
    }

    func testThisDeviceKeepingItsOwnSendsNothingSoSaysNothing() async throws {
        let (env, transport) = try await oneAccount(local: true)
        let me = try BareJID(account)
        await env.setPrivacyChoice(.sendChatStates, on: true, account: me)
        XCTAssertTrue(unsyncedWrites(transport).isEmpty)
        var settings = env.privacySettings
        settings.unsynced.insert(me)
        XCTAssertFalse(settings.isUnsynced(me), "a mark from before keeping its own is not said either")
        XCTAssertNil(AccountPrivacyScreen.note(settings, account: me))
    }

    func testNotSyncedYetStandsAboveTheOtherDevicesLine() throws {
        var settings = AppPrivacySettings()
        let me = try BareJID(account)
        settings.accounts[me] = TackyTypes.PrivacyStatus(fromWire: Self.status([], devices: [["dev": 11, "local": true]]))
        settings.ownDevices[me] = 22
        settings.unsynced = [me]
        XCTAssertEqual(AccountPrivacyScreen.note(settings, account: me), "Not synced yet\n1 other device keeps its own")
    }
}
