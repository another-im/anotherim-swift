import AnotherModels
import Foundation
import LocalAuthentication
import XCTest
@testable import AnotherIM

/// `SettingsClient.live`: the app's settings read and written (only what
/// changed goes to the backend), the lock's settings, the logs and the backup.
@MainActor
final class SettingsLiveTests: XCTestCase {
    /// Every default these settings keep, cleared around each test.
    private var keys: [String] {
        [
            "deliveryReceipts", "typingStatus", "callsFromUnknown", "messagesFromUnknown", "linkPreviews",
            "mediaAutodownload", "accessMediaFromFiles", "fileLimitForWifi", "fileLimitForMobileData",
            "chatAutofocusAllowed", Appearance.key, AppEnvironment.pinChosenKey
        ]
    }

    override func setUp() async throws {
        try await super.setUp()
        keys.forEach(UserDefaults.standard.removeObject(forKey:))
    }

    override func tearDown() async throws {
        keys.forEach(UserDefaults.standard.removeObject(forKey:))
        try await super.tearDown()
    }

    private func settingSets(_ transport: FakeTransport) -> [String] {
        transport.calls("setting", "set").map { "\($0.args["key"].stringValue)=\($0.args["value"].stringValue)" }
    }

    func testThePrivacyIsReadAndOnlyItsChangesSent() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = SettingsClient.live(env)
        XCTAssertEqual(client.privacy(), PrivacySettings(deliveryReceipts: true, typingStatus: true, messagesFromStrangers: true, callsFromStrangers: true))

        let quiet = PrivacySettings(deliveryReceipts: false, typingStatus: false, messagesFromStrangers: false, callsFromStrangers: false, linkPreviews: .never)
        transport.clear()
        await client.setPrivacy(quiet)
        XCTAssertEqual(settingSets(transport), ["send_chat_markers=0", "send_chat_states=0", "messages_from_strangers=0", "link_previews=never"])
        XCTAssertEqual(client.privacy(), quiet, "the calls are the app's own")

        transport.clear()
        await client.setPrivacy(quiet)
        XCTAssertEqual(settingSets(transport), [], "nothing changed, nothing sent")
    }

    func testAnUnknownLinkPreviewWordIsTheSendersPreviews() async throws {
        UserDefaults.standard.set("sometimes", forKey: "linkPreviews")
        let (env, _, _) = try await liveEnvironment()
        XCTAssertEqual(SettingsClient.live(env).privacy().linkPreviews, .sender)
    }

    func testTheAppearanceIsTheRootsOwnKey() async throws {
        let (env, _, _) = try await liveEnvironment()
        let client = SettingsClient.live(env)
        XCTAssertEqual(client.appearance(), .system)
        client.setAppearance(.dark)
        XCTAssertEqual(UserDefaults.standard.string(forKey: Appearance.key), "dark")
        XCTAssertEqual(client.appearance(), .dark)
        UserDefaults.standard.set("sepia", forKey: Appearance.key)
        XCTAssertEqual(client.appearance(), .system)
    }

    func testTheChatAutofocusAndTheAttachments() async throws {
        let (env, _, _) = try await liveEnvironment()
        let client = SettingsClient.live(env)

        let focus = client.chatAutofocus()
        client.setChatAutofocus(!focus)
        XCTAssertEqual(client.chatAutofocus(), !focus)

        let old = client.attachments()
        let new = AttachmentSettings(
            automaticDownload: !old.automaticDownload, accessFromFiles: !old.accessFromFiles,
            wifiLimitMegabytes: 500, cellularLimitMegabytes: old.cellularLimitMegabytes == 7 ? 8 : 7
        )
        await client.setAttachments(new)
        let read = client.attachments()
        XCTAssertEqual(read.automaticDownload, new.automaticDownload)
        XCTAssertEqual(read.accessFromFiles, new.accessFromFiles)
        XCTAssertEqual(read.wifiLimitMegabytes, 100, "clamped")
        XCTAssertEqual(read.cellularLimitMegabytes, new.cellularLimitMegabytes)
        await client.setAttachments(read)
        XCTAssertEqual(client.attachments(), read)
    }

    func testTheAutolockAndTheLock() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = SettingsClient.live(env)

        answers["storage info"] = ["slots": ["device"], "autolock": 300]
        let seconds = await client.autolock()
        XCTAssertEqual(seconds, 300)
        answers.refuse("storage info")
        let unknown = await client.autolock()
        XCTAssertNil(unknown)

        let saved = await client.setAutolock(60)
        XCTAssertNil(saved)
        XCTAssertEqual(transport.args("storage", "set_autolock")["seconds"].intValue, 60)
        answers.refuse("storage set_autolock", "locked")
        let refused = await client.setAutolock(60)
        XCTAssertEqual(refused, "locked")

        await client.lockNow()
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
    }

    func testThePinIsOnOnlyWhenChosenAndInTheStore() async throws {
        let (env, _, answers) = try await liveEnvironment()
        let client = SettingsClient.live(env)
        answers["storage info"] = ["slots": ["pin", "device"]]
        let unchosen = await client.pinEnabled()
        XCTAssertFalse(unchosen)

        UserDefaults.standard.set(true, forKey: AppEnvironment.pinChosenKey)
        let chosen = await client.pinEnabled()
        XCTAssertTrue(chosen)
        answers["storage info"] = ["slots": ["device"]]
        let gone = await client.pinEnabled()
        XCTAssertFalse(gone)
    }

    func testThePinIsClearedOnlyBehindThePersonsPasscode() async throws {
        let person = StandInPerson()
        let (env, transport, _) = try await liveEnvironment(presence: person.keys)
        let client = SettingsClient.live(env)

        person.available = false
        let onlyLock = await client.clearPin()
        XCTAssertNotNil(onlyLock, "no passcode: the PIN is the only lock")
        person.available = true
        person.refusal = LAError(.userCancel)
        let cancelled = await client.clearPin()
        XCTAssertEqual(cancelled, "")
        XCTAssertTrue(transport.calls("storage", "clear_pin").isEmpty)

        person.refusal = nil
        let cleared = await client.clearPin()
        XCTAssertNil(cleared)
        XCTAssertEqual(transport.calls("storage", "clear_pin").count, 1)
    }

    func testThePresenceKeyIsTheDevicesKind() async throws {
        let person = StandInPerson()
        let (env, _, _) = try await liveEnvironment(presence: person.keys)
        let client = SettingsClient.live(env)
        _ = client.biometry()

        person.available = false
        XCTAssertEqual(client.presenceKey(), .noPasscode)
        person.available = true
        XCTAssertEqual(client.presenceKey(), .software)
        person.hardware = true
        XCTAssertEqual(client.presenceKey(), .hardware)
    }

    func testTheVersionsAndTheLogs() async throws {
        let (env, _, _) = try await liveEnvironment()
        let client = SettingsClient.live(env)
        let versions = client.versions()
        XCTAssertEqual(versions.app, AppVersion.version)
        XCTAssertEqual(versions.backend, AppVersion.tacky)

        _ = try await client.exportLogs()
        try await client.deleteLogs()
    }

    func testABackupIsSealedIntoATemporaryFile() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = SettingsClient.live(env)

        let url = try await client.exportBackup("correct horse", true)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("another.im-"), url.lastPathComponent)
        XCTAssertEqual(url.pathExtension, "aimbak")
        XCTAssertEqual(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL, FileManager.default.temporaryDirectory.standardizedFileURL)
        let args = transport.args("storage", "export")
        XCTAssertEqual(args["path"].stringValue, url.path)
        XCTAssertEqual(args["format"].stringValue, "sealed")
        XCTAssertEqual(args["passphrase"].stringValue, "correct horse")
        XCTAssertEqual(args["passwords"].boolValue, true)

        try Data("old".utf8).write(to: url)
        answers.refuse("storage export", "disk full")
        do {
            _ = try await client.exportBackup("correct horse", false)
            XCTFail("a refused export throws")
        } catch {
            XCTAssertEqual(error as? XMPPError, XMPPError(.backend, "disk full"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "a failed export leaves the earlier one")
    }
}
