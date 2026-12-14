import Foundation
import XCTest
@testable import AnotherIM

/// The privacy page's switches (anotherim-js views/preferences.ts): each
/// toggle's `setting set` key and word, what a stored word reads as, the
/// typed phrase before history stops being kept, the XEP-0441 archive switch,
/// and the XEP-0319 idle stamp.
@MainActor
final class PrivacySettingsTests: XCTestCase {
    private let account = "me@example.org"

    private struct Written {
        let setting: PrivacySwitch
        let on: Bool
        let args: JSONValue

        init(_ setting: PrivacySwitch, _ on: Bool, _ args: JSONValue) {
            self.setting = setting
            self.on = on
            self.args = args
        }
    }

    // MARK: - Keys and words

    func testEachSwitchWritesTheWebsKeyAndWord() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()

        // Each switch, turned which way, and the key and word written.
        let cases: [Written] = [
            Written(.contactsFirst, true, ["key": "contacts_first", "value": "1"]),
            Written(.contactsFirst, false, ["key": "contacts_first", "value": "0"]),
            Written(.shareLastActive, false, ["key": "send_idle", "value": "0"]),
            Written(.shareLastActive, true, ["key": "send_idle", "value": "1"]),
            Written(.linkPreviews, true, ["key": "link_previews", "value": "always"]),
            Written(.linkPreviews, false, ["key": "link_previews", "value": "never"]),
            Written(.profileStyles, false, ["key": "profile_styles", "value": "0"]),
            Written(.profileStyles, true, ["key": "profile_styles", "value": "1"]),
            Written(.legacyFileMetadata, false, ["key": "legacy_file_metadata", "value": "0"]),
            Written(.preserveHistory, false, ["key": "preserve_history", "value": "0"]),
            Written(.preserveHistory, true, ["key": "preserve_history", "value": "1"]),
            Written(.messagesFromStrangers, true, ["key": "messages_from_strangers", "value": "1"]),
            Written(.callsFromStrangers, false, ["key": "calls_from_strangers", "value": "0"]),
            Written(.relayOnly, true, ["key": "ice_relay_only", "value": "1"]),
            Written(.relayOnly, false, ["key": "ice_relay_only", "value": "0"]),
            Written(.roomMarkersPublic, true, ["key": "room_markers_public", "value": "1"]),
            Written(.roomMarkersPublic, false, ["key": "room_markers_public", "value": "0"])
        ]
        for written in cases {
            await env.setPrivacySwitch(written.setting, on: written.on)
            let frame = try XCTUnwrap(transport.last("setting", "set"))
            // A notify, installation-wide: no token, no account.
            XCTAssertNil(frame.token)
            XCTAssertEqual(frame.args, written.args, "\(written.setting) \(written.on)")
            XCTAssertEqual(env.privacySettings.isOn(written.setting), written.on)
        }
    }

    func testAWordNeverWrittenKeepsTheDefault() {
        let read = PrivacySwitch.read([:])
        XCTAssertEqual(read[.contactsFirst], false)
        XCTAssertEqual(read[.shareLastActive], true)
        XCTAssertEqual(read[.linkPreviews], true)
        XCTAssertEqual(read[.legacyFileMetadata], true)
        XCTAssertEqual(read[.preserveHistory], true)
        // libtacky drops a stranger's message and call unless told.
        XCTAssertEqual(read[.messagesFromStrangers], false)
        XCTAssertEqual(read[.callsFromStrangers], false)
        XCTAssertEqual(read[.relayOnly], false)
        // libtacky 1.2.22: our read markers go to private rooms alone unless told.
        XCTAssertEqual(read[.roomMarkersPublic], false)
        XCTAssertEqual(read, PrivacySwitch.defaults)
    }

    func testStoredWordsReadAsTheWebReadsThem() {
        let read = PrivacySwitch.read([
            "contacts_first": "yes",
            "send_idle": "0",
            // libtacky's own default, the old "Show received": on.
            "link_previews": "sender",
            "legacy_file_metadata": "0",
            "preserve_history": "1"
        ])
        XCTAssertEqual(read[.contactsFirst], true)
        XCTAssertEqual(read[.shareLastActive], false)
        XCTAssertEqual(read[.linkPreviews], true)
        XCTAssertEqual(read[.legacyFileMetadata], false)
        XCTAssertEqual(read[.preserveHistory], true)
        XCTAssertFalse(PrivacySwitch.linkPreviews.isOn(stored: "never"))
        XCTAssertFalse(PrivacySwitch.contactsFirst.isOn(stored: "0"))
    }

    func testTheSwitchesAreReadInOneRequest() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in ["send_idle": "0", "link_previews": ""] }
        let values = try await api.settingGetMany(PrivacySwitch.allCases.map(\.key))
        XCTAssertEqual(values, ["send_idle": "0", "link_previews": ""])
        XCTAssertEqual(
            transport.last("setting", "get_many")?.args,
            ["keys": [
                "send_chat_markers", "send_chat_states", "contacts_first", "send_idle", "link_previews", "legacy_file_metadata", "preserve_history",
                "messages_from_strangers", "calls_from_strangers", "ice_relay_only", "room_markers_public", "profile_styles"
            ]]
        )
    }

    // MARK: - Strangers

    /// The strangers' switches are the backend's, as the others: unset, a
    /// stranger is dropped, and the app shows it so until told otherwise.
    func testStrangersSwitchesAreReadFromTheBackend() async throws {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "setting get_many": ["messages_from_strangers": "1", "calls_from_strangers": "0"]
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        XCTAssertFalse(env.privacySettings.isOn(.messagesFromStrangers))
        XCTAssertFalse(env.privacySettings.isOn(.callsFromStrangers))
        try await env.xmppRuntime().start()
        // The store's opening reads them.
        await env.refreshAppState()

        XCTAssertTrue(env.privacySettings.isOn(.messagesFromStrangers))
        XCTAssertFalse(env.privacySettings.isOn(.callsFromStrangers))
        // Read, never written over at the store's opening.
        XCTAssertTrue(transport.calls("setting", "set").filter { $0.args["key"].stringValue.hasSuffix("_strangers") }.isEmpty)
    }

    func testCallsFromStrangersFollowTheMessagesUntilWritten() {
        var settings = AppPrivacySettings()
        settings.read(["messages_from_strangers": "1"])
        XCTAssertTrue(settings.isOn(.callsFromStrangers))
        settings.set(.messagesFromStrangers, on: false)
        XCTAssertFalse(settings.isOn(.callsFromStrangers), "unset, it follows the messages")

        settings.set(.callsFromStrangers, on: true)
        settings.set(.messagesFromStrangers, on: true)
        settings.set(.messagesFromStrangers, on: false)
        XCTAssertTrue(settings.isOn(.callsFromStrangers), "written, it keeps its own word")

        settings.read(["messages_from_strangers": "0", "calls_from_strangers": "1"])
        XCTAssertTrue(settings.isOn(.callsFromStrangers))
        XCTAssertFalse(settings.isOn(.messagesFromStrangers))
    }

    // MARK: - Turning history preservation off

    func testOnlyTheTypedPhraseStopsPreservingHistory() {
        XCTAssertTrue(PrivacySettingsScreen.confirmsStop("Yes, I understand"))
        XCTAssertTrue(PrivacySettingsScreen.confirmsStop("  yes, i understand "))
        XCTAssertFalse(PrivacySettingsScreen.confirmsStop(""))
        XCTAssertFalse(PrivacySettingsScreen.confirmsStop("Yes"))
        XCTAssertFalse(PrivacySettingsScreen.confirmsStop("Yes I understand"))
    }

    // MARK: - Keep history on the server (XEP-0441)

    private func connectedRuntime(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> (XMPPRuntime, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests(reply)
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        let jid = try BareJID(account)
        await waitUntil { await runtime.state(for: jid) == .ready }
        return (runtime, transport)
    }

    func testTheArchiveSwitchPassesTheListsBackWhole() async throws {
        let (runtime, transport) = try await connectedRuntime { frame in
            switch "\(frame.module) \(frame.method)" {
            case "mam prefs":
                return ["default": "roster", "always": ["a@example.org"], "never": ["b@example.org"]]

            case "mam set_prefs":
                return ["default": frame.args["default"], "always": frame.args["always"], "never": frame.args["never"]]

            default:
                return .null
            }
        }
        let history = ServerHistory(runtime: runtime)
        await history.load(accounts: [try BareJID(account), try BareJID("offline@example.org")])
        // The account not connected is not covered, nor asked.
        XCTAssertEqual(history.accounts, [account])
        XCTAssertEqual(transport.calls("mam", "prefs").count, 1)
        XCTAssertTrue(history.keeps)

        await history.setKeep(false)
        XCTAssertEqual(
            transport.last("mam", "set_prefs")?.args,
            ["acc": .string(account), "default": "never", "always": ["a@example.org"], "never": ["b@example.org"]]
        )
        XCTAssertFalse(history.keeps)

        // Already off: nothing is sent again.
        await history.setKeep(false)
        XCTAssertEqual(transport.calls("mam", "set_prefs").count, 1)

        await history.setKeep(true)
        XCTAssertEqual(transport.last("mam", "set_prefs")?.args["default"], "always")
        XCTAssertTrue(history.keeps)
        XCTAssertNil(history.errorMessage)
    }

    func testARefusedArchiveChangeIsPutBackAndSaid() async throws {
        let transport = FakeTransport()
        let runtime = XMPPRuntime(logger: AppLogger(), transport: transport)
        try await runtime.start()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "set_prefs" {
                transport.fail(token, "forbidden")
            } else {
                transport.answer(token, frame.method == "prefs" ? ["default": "always", "always": [], "never": []] : .null)
            }
        }
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        let jid = try BareJID(account)
        await waitUntil { await runtime.state(for: jid) == .ready }

        let history = ServerHistory(runtime: runtime)
        await history.load(accounts: [jid])
        await history.setKeep(false)
        XCTAssertTrue(history.keeps)
        XCTAssertNotNil(history.errorMessage)
    }

    func testAServerWithoutPreferencesHasNoSwitch() async throws {
        let transport = FakeTransport()
        let runtime = XMPPRuntime(logger: AppLogger(), transport: transport)
        try await runtime.start()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "prefs" {
                transport.fail(token, "feature-not-implemented")
            } else {
                transport.answer(token, .null)
            }
        }
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        let jid = try BareJID(account)
        await waitUntil { await runtime.state(for: jid) == .ready }

        let history = ServerHistory(runtime: runtime)
        await history.load(accounts: [jid])
        XCTAssertTrue(history.accounts.isEmpty)
    }

    // MARK: - Idle time (XEP-0319)

    func testTheIdleStampIsMicrosecondsAndANotify() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let date = Date(timeIntervalSince1970: 1_700_000_000.25)
        XCTAssertEqual(IdleReport.microseconds(date), 1_700_000_000_250_000)
        await api.presenceSetIdle(account, sinceMicroseconds: IdleReport.microseconds(date))
        let frame = try XCTUnwrap(transport.last("presence", "set_idle"))
        XCTAssertNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": .string(account), "since": 1_700_000_000_250_000])
    }

    // MARK: - Nothing written, nothing shown

    func testASwitchNotWrittenIsNotShownFlipped() async {
        let transport = FakeTransport()
        // The backend never started: nothing can take the word.
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.setPrivacySwitch(.contactsFirst, on: true)
        XCTAssertFalse(env.privacySettings.isOn(.contactsFirst))
        XCTAssertNil(transport.last("setting", "set"))
    }

    // MARK: - Link previews in libtacky's default

    func testLinkPreviewsSayWhetherOursAreFetched() {
        var settings = AppPrivacySettings()
        settings.read(["link_previews": "sender"])
        XCTAssertTrue(settings.isOn(.linkPreviews))
        XCTAssertFalse(settings.linkPreviewsSent, "the default shows received ones and fetches nothing")
        settings.read([:])
        XCTAssertTrue(settings.isOn(.linkPreviews))
        XCTAssertFalse(settings.linkPreviewsSent)
        settings.read(["link_previews": "always"])
        XCTAssertTrue(settings.linkPreviewsSent)
        settings.set(.linkPreviews, on: false)
        XCTAssertFalse(settings.isOn(.linkPreviews))
        XCTAssertFalse(settings.linkPreviewsSent)
        settings.set(.linkPreviews, on: true)
        XCTAssertTrue(settings.linkPreviewsSent)
    }

    // MARK: - Idle stamp in order

    func testTheIdleStampIsSentWhenAwayAndClearedOnReturn() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let report = IdleReport()
        let away = Date(timeIntervalSince1970: 1_700_000_000)
        let accounts = [account, "other@example.org"]

        // Done when it returns: the caller suspends the sockets after it.
        await report.wentAway(at: away, accounts: accounts, sharing: true, inCall: false, api: api)
        let stamps = transport.calls("presence", "set_idle")
        XCTAssertEqual(stamps.map { $0.args["acc"].stringValue }, accounts)
        XCTAssertEqual(stamps.first?.args["since"].int64Value, IdleReport.microseconds(away))

        await report.cameBack(api: api)
        let cleared = transport.calls("presence", "set_idle").suffix(2)
        XCTAssertEqual(cleared.map { $0.args["since"].int64Value }, [0, 0])
        XCTAssertTrue(report.stamped.isEmpty)

        // Nothing stamped, nothing to clear.
        await report.cameBack(api: api)
        XCTAssertEqual(transport.calls("presence", "set_idle").count, 4)
    }

    func testNoIdleStampOnACallOrWithTheSwitchOff() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let report = IdleReport()
        await report.wentAway(at: .now, accounts: [account], sharing: true, inCall: true, api: api)
        await report.wentAway(at: .now, accounts: [account], sharing: false, inCall: false, api: api)
        await report.cameBack(api: api)
        XCTAssertTrue(transport.calls("presence", "set_idle").isEmpty)
    }

    // MARK: - The archive switch once online

    func testTheArchiveSwitchAppearsWhenAnAccountComesOnline() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            frame.method == "prefs" ? ["default": "always", "always": [], "never": []] : .null
        }
        let jid = try BareJID(account)
        let history = ServerHistory(runtime: runtime)
        await history.load(accounts: [jid])
        XCTAssertTrue(history.accounts.isEmpty)

        let watching = Task { await history.reloadWhenReady { () -> [BareJID] in [jid] } }
        defer { watching.cancel() }
        await settle()
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await waitUntil { @MainActor in history.accounts == [self.account] }
    }

    func testEveryAccountsArchiveIsAskedAtOnce() async throws {
        let transport = FakeTransport()
        let runtime = XMPPRuntime(logger: AppLogger(), transport: transport)
        try await runtime.start()
        // Held unanswered until both asks are out: a serial load would
        // never send the second.
        transport.onSend = { [weak transport] frame in
            guard let transport, frame.token != nil, frame.method == "prefs" else { return }
            let asks = transport.calls("mam", "prefs")
            guard asks.count == 2 else { return }
            for ask in asks {
                if let token = ask.token { transport.answer(token, ["default": "roster", "always": [], "never": []]) }
            }
        }
        let other = "other@example.org"
        for acc in [account, other] {
            transport.emit("conn", "State", ["acc": .string(acc), "state": "connected"])
        }
        let jids = [try BareJID(account), try BareJID(other)]
        for jid in jids {
            await waitUntil { await runtime.state(for: jid) == .ready }
        }
        let history = ServerHistory(runtime: runtime)
        await history.load(accounts: jids)
        XCTAssertEqual(history.accounts, [account, other])
    }
}
