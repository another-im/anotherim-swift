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
            Written(.linkPreviews, true, ["key": "link_previews", "value": "always"]),
            Written(.linkPreviews, false, ["key": "link_previews", "value": "never"]),
            Written(.profileStyles, false, ["key": "profile_styles", "value": "0"]),
            Written(.profileStyles, true, ["key": "profile_styles", "value": "1"]),
            Written(.legacyFileMetadata, false, ["key": "legacy_file_metadata", "value": "0"]),
            Written(.preserveHistory, false, ["key": "preserve_history", "value": "0"]),
            Written(.preserveHistory, true, ["key": "preserve_history", "value": "1"]),
            Written(.relayOnly, true, ["key": "ice_relay_only", "value": "1"]),
            Written(.relayOnly, false, ["key": "ice_relay_only", "value": "0"])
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
        XCTAssertEqual(read[.linkPreviews], true)
        XCTAssertEqual(read[.legacyFileMetadata], false, "libtacky sends none unless it is 1")
        XCTAssertEqual(read[.preserveHistory], true)
        XCTAssertEqual(read[.relayOnly], false)
        XCTAssertEqual(read[.profileStyles], true)
        XCTAssertEqual(read, PrivacySwitch.defaults)
    }

    func testStoredWordsReadAsTheWebReadsThem() {
        let read = PrivacySwitch.read([
            // libtacky's own default, the old "Show received": on.
            "link_previews": "sender",
            "legacy_file_metadata": "0",
            "preserve_history": "1",
            "ice_relay_only": "1"
        ])
        XCTAssertEqual(read[.linkPreviews], true)
        XCTAssertEqual(read[.legacyFileMetadata], false)
        XCTAssertTrue(PrivacySwitch.legacyFileMetadata.isOn(stored: "1"))
        XCTAssertEqual(read[.preserveHistory], true)
        XCTAssertEqual(read[.relayOnly], true)
        XCTAssertFalse(PrivacySwitch.linkPreviews.isOn(stored: "never"))
    }

    func testTheSwitchesAreReadInOneRequest() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in ["profile_styles": "0", "link_previews": ""] }
        let values = try await api.settingGetMany(PrivacySwitch.allCases.map(\.key))
        XCTAssertEqual(values, ["profile_styles": "0", "link_previews": ""])
        XCTAssertEqual(
            transport.last("setting", "get_many")?.args,
            ["keys": ["link_previews", "legacy_file_metadata", "preserve_history", "ice_relay_only", "profile_styles"]]
        )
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

    func testASwitchNotWrittenIsNotShownFlipped() async throws {
        let transport = FakeTransport()
        // The backend never started: nothing can take the word.
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.setPrivacySwitch(.relayOnly, on: true)
        XCTAssertFalse(env.privacySettings.isOn(.relayOnly))
        await env.setPrivacyChoice(.messagesFromStrangers, on: true, account: try BareJID(account))
        XCTAssertFalse(env.privacySettings.isOn(.messagesFromStrangers, account: try BareJID(account)))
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

    func testEachStoredWordShowsItsValueAndAnyOtherFromOthers() {
        var settings = AppPrivacySettings()
        XCTAssertEqual(settings.linkPreviews, .sender, "before the backend answers")
        for (stored, shown) in [("never", LinkPreviewChoice.never), ("sender", .sender), ("always", .always), ("", .sender), ("everyone", .sender)] {
            settings.read(["link_previews": stored])
            XCTAssertEqual(settings.linkPreviews, shown, stored)
            XCTAssertEqual(settings.isOn(.linkPreviews), shown != .never, "previews shown: \(stored)")
            XCTAssertEqual(settings.linkPreviewsSent, shown == .always, "ours fetched: \(stored)")
        }
    }

    func testEachPickWritesItsWord() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        for choice in [LinkPreviewChoice.always, .never, .sender] {
            await env.setLinkPreviews(choice)
            XCTAssertEqual(transport.last("setting", "set")?.args, ["key": "link_previews", "value": .string(choice.rawValue)])
            XCTAssertEqual(env.privacySettings.linkPreviews, choice)
            XCTAssertEqual(env.privacySettings.isOn(.linkPreviews), choice != .never)
        }
    }

    func testLinkPreviewsNeverWrittenShowFromOthersAndStayUnwritten() async throws {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "account list": []
            case "setting get_many": ["link_previews": ""]
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        await env.reloadPrivacySwitches()
        XCTAssertEqual(env.privacySettings.linkPreviews, .sender)
        XCTAssertTrue(transport.calls("setting", "set").filter { $0.args["key"] == "link_previews" }.isEmpty)
    }

    // MARK: - Idle stamp in order

    func testTheIdleStampIsSentWhenAwayAndClearedOnReturn() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let report = IdleReport()
        let away = Date(timeIntervalSince1970: 1_700_000_000)
        let accounts = [account, "other@example.org"]

        // Done when it returns: the caller suspends the sockets after it.
        await report.wentAway(at: away, accounts: accounts, inCall: false, api: api)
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

    func testNoIdleStampOnACall() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let report = IdleReport()
        await report.wentAway(at: .now, accounts: [account], inCall: true, api: api)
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
