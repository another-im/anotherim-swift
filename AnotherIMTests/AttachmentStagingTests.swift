import Foundation
import XCTest
@testable import AnotherIM

/// A file put in the composer's tray goes up at once and waits there
/// (AttachmentService.stage) while the chat's files go up encrypted; a
/// chat in the clear puts nothing up before Send. Nothing is sent until
/// Send, which sends what went up while the chat still encrypts as it did
/// and waits for what is still going; the tray's cross stops it.
/// Over the fake backend, as AttachmentRoomSendTests: the slot, the PUT
/// (`http upload`, held when a test wants it still going) and the share.
final class AttachmentStagingTests: XCTestCase {
    private static let chat = "bob@example.org"
    private static let getURL = "https://up.example.org/get/a.txt"

    /// What the backend is asked to do, and the PUTs it was told to hold.
    private final class Backend: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [JSONValue] = []
        private var failures = 0
        /// The chat's files go up encrypted (an OMEMO chat), as `upload_encrypt` and the slot say: only such a file
        /// goes up ahead of Send.
        var encrypt = true
        /// What `upload_encrypt` says when it differs from the slot: the chat changed between the two.
        var asked: Bool?
        /// The type the slot says the PUT states, if any.
        var contentType: String?

        /// The next `count` PUTs answer 500.
        func failNext(_ count: Int) {
            lock.withLock { failures = count }
        }

        private var hold = false

        /// Whether to hold the PUTs rather than answer them.
        var holding: Bool {
            get { lock.withLock { hold } }
            set { lock.withLock { hold = newValue } }
        }

        func reply(_ frame: FakeTransport.SentFrame) -> JSONValue? {
            switch "\(frame.module) \(frame.method)" {
            case "message upload_encrypt":
                return .bool(asked ?? encrypt)

            case "message upload_slot":
                return [
                    "put_url": "https://up.example.org/put/a.txt",
                    "get_url": .string(AttachmentStagingTests.getURL),
                    "headers": .array([]),
                    "max_file_size": 0,
                    "encrypt": .bool(encrypt),
                    "content_type": contentType.map { .string($0) } ?? .null
                ]

            case "http upload":
                return lock.withLock {
                    if hold, let token = frame.token {
                        held.append(token)
                        return nil
                    }
                    if failures > 0 {
                        failures -= 1
                        return ["status": 500, "body": "", "url": "https://up.example.org/put/a.txt"]
                    }
                    return ["status": 201, "body": "", "url": "https://up.example.org/put/a.txt"]
                }

            default:
                return nil
            }
        }

        /// The held PUTs, oldest first, taken.
        func takeHeld() -> [JSONValue] {
            lock.withLock {
                defer { held = [] }
                return held
            }
        }
    }

    /// What the tray was told, in order.
    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [PendingUpload] = []

        func note(_ upload: PendingUpload) {
            lock.withLock { all.append(upload) }
        }

        var last: PendingUpload? {
            lock.withLock { all.last }
        }
    }

    private struct Fixture {
        let service: AttachmentService
        let transport: FakeTransport
        let backend: Backend
        let account: BareJID
        let file: URL
    }

    private func makeFixture() async throws -> Fixture {
        let (runtime, transport) = try await makeRuntime()
        let backend = Backend()
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            // A cancelled PUT answers as the backend does: the error `cancelled`.
            if frame.module == "http", frame.method == "cancel" {
                for token in backend.takeHeld() {
                    transport.fail(token, "cancelled")
                }
                return
            }
            guard let token = frame.token, let data = backend.reply(frame) else { return }
            transport.answer(token, data)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentStagingTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: file)
        let service = AttachmentService(
            runtime: runtime,
            logger: AppLogger(),
            store: try AttachmentStore(rootURL: root.appendingPathComponent("store")),
            automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 0, cellularMaximumByteCount: 0)
        )
        return Fixture(service: service, transport: transport, backend: backend, account: try BareJID("ann@example.org"), file: file)
    }

    private func picked(_ fixture: Fixture, name: String = "a.txt", temporary: Bool = false) -> PickedAttachment {
        PickedAttachment(source: .file(fixture.file), name: name, mime: "text/plain", size: 5, temporary: temporary)
    }

    /// Stage `item` and wait until the tray hears it is up.
    private func stageUp(_ item: PickedAttachment, _ fixture: Fixture, _ reports: Reports) async {
        await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) }
        XCTAssertEqual(reports.last?.fraction, 1, "up")
        XCTAssertNil(reports.last?.error)
    }

    // MARK: - Ahead of Send

    func testAStagedFileGoesUpAndNothingIsSent() async throws {
        let fixture = try await makeFixture()
        let reports = Reports()

        await stageUp(picked(fixture), fixture, reports)
        await settle()

        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 1)
        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 1)
        XCTAssertNil(fixture.transport.last("message", "send_file"), "no message without Send")
        XCTAssertNil(fixture.transport.last("message", "send_album"))
        let listed = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertTrue(listed.isEmpty, "the tray's tile shows it, not the chat's list")
    }

    func testSendAfterTheUploadSendsWhatWentUpWithItsCaption() async throws {
        let fixture = try await makeFixture()
        let reports = Reports()
        let item = picked(fixture, temporary: true)
        await stageUp(item, fixture, reports)

        try await fixture.service.send(item.captioned("look"), account: fixture.account, chat: Self.chat)

        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 1, "not uploaded again")
        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 1)
        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"))
        XCTAssertTrue(Self.isShare(sent.args["url"]))
        XCTAssertEqual(sent.args["caption"], "look")
        XCTAssertEqual(sent.args["name"], "a.txt")
        let listed = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertTrue(listed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path), "sent: Send's now, the temporary copy goes")
    }

    func testSendWhileItIsStillGoingUpWaitsAndThenSends() async throws {
        let fixture = try await makeFixture()
        fixture.backend.holding = true
        let reports = Reports()
        let item = picked(fixture)
        let staging = Task { _ = await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) } }
        await waitUntil { fixture.transport.last("http", "upload") != nil }

        let send = Task { try await fixture.service.send(item, account: fixture.account, chat: Self.chat) }
        await settle()
        XCTAssertNil(fixture.transport.last("message", "send_file"), "nothing goes before the bytes are up")
        let listed = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertEqual(listed.map(\.id), [item.id], "Send's now: the chat lists it while it goes")

        fixture.backend.holding = false
        let token = try XCTUnwrap(fixture.backend.takeHeld().first)
        fixture.transport.answer(token, ["status": 201, "body": "", "url": "https://up.example.org/put/a.txt"])
        try await send.value
        await staging.value

        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 1, "the one upload")
        XCTAssertTrue(Self.isShare(fixture.transport.last("message", "send_file")?.args["url"]))
        let left = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertTrue(left.isEmpty)
    }

    func testTheCrossStopsTheUploadAndLeavesTheFileToTheTray() async throws {
        let fixture = try await makeFixture()
        fixture.backend.holding = true
        let reports = Reports()
        let item = picked(fixture, temporary: true)
        let staging = Task { _ = await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) } }
        await waitUntil { fixture.transport.last("http", "upload") != nil }

        await fixture.service.unstage(id: item.id, account: fixture.account)
        await staging.value
        await settle()

        XCTAssertNotNil(fixture.transport.last("http", "cancel"), "the PUT is stopped")
        XCTAssertNil(fixture.transport.last("message", "send_file"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.file.path), "the tray deletes its own copy")
        let listed = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertTrue(listed.isEmpty)

        // Gone for Send as well: a Send naming it uploads it afresh.
        fixture.backend.holding = false
        try await fixture.service.send(item, account: fixture.account, chat: Self.chat)
        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 2)
    }

    func testAFailedUploadIsToldAndGoesAgainOnRetryOrOnSend() async throws {
        let fixture = try await makeFixture()
        fixture.backend.failNext(2)
        let reports = Reports()
        let item = picked(fixture)

        await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) }
        XCTAssertNotNil(reports.last?.error, "the tile shows it failed")

        // The tile's retry: it runs again, and fails again.
        await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) }
        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 2)
        XCTAssertNotNil(reports.last?.error)
        XCTAssertNil(fixture.transport.last("message", "send_file"), "a failure sends nothing either")

        // Send with it failed: it goes up once more, then out.
        try await fixture.service.send(item, account: fixture.account, chat: Self.chat)
        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 3)
        XCTAssertTrue(Self.isShare(fixture.transport.last("message", "send_file")?.args["url"]))
    }

    func testStagedFilesGoAsOneAlbumWithOneCaption() async throws {
        let fixture = try await makeFixture()
        let reports = Reports()
        let items = [picked(fixture, name: "a.png"), picked(fixture, name: "b.png")]
        for item in items {
            await stageUp(item, fixture, reports)
        }

        try await fixture.service.sendAlbum(items, caption: "trip", account: fixture.account, chat: Self.chat)

        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 2, "each uploaded once, ahead")
        let album = try XCTUnwrap(fixture.transport.last("message", "send_album"))
        XCTAssertEqual(album.args["caption"], "trip")
        XCTAssertEqual(album.args["files"].arrayValue.map { $0["name"] }, ["a.png", "b.png"])
        XCTAssertTrue(Self.isShare(album.args["files"].arrayValue.first?["url"]))
        XCTAssertNil(fixture.transport.last("message", "send_file"))
    }

    func testFilesSentAsSpoilersGoOneByOneTheCaptionWithTheLast() async throws {
        let fixture = try await makeFixture()
        let items = [picked(fixture, name: "a.png"), picked(fixture, name: "b.png")]

        try await fixture.service.sendAlbum(items, caption: "trip", options: ChatSendOptions(spoiler: ""), account: fixture.account, chat: Self.chat)

        XCTAssertNil(fixture.transport.last("message", "send_album"), "an album is hidden by nothing")
        let files = fixture.transport.calls("message", "send_file")
        XCTAssertEqual(files.map { $0.args["name"] }, ["a.png", "b.png"])
        XCTAssertEqual(files.map { $0.args["spoiler"].boolValue }, [true, true])
        XCTAssertEqual(files.map { $0.args["caption"] }, [.null, "trip"], "the words come after the pictures, hidden with the last")
        XCTAssertEqual(files.first?.args["spoiler_hint"], .null)
    }

    func testAnEncryptedUploadKeepsItsKeyInTheURLForTheLaterSend() async throws {
        let fixture = try await makeFixture()
        let reports = Reports()
        let item = picked(fixture)
        await stageUp(item, fixture, reports)
        XCTAssertNotEqual(fixture.transport.last("http", "upload")?.args["type"], "text/plain", "ciphertext goes up as such")

        try await fixture.service.send(item.captioned("secret"), account: fixture.account, chat: Self.chat)

        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"))
        let url = sent.args["url"].stringValue
        XCTAssertTrue(url.hasPrefix("aesgcm://up.example.org/get/a.txt#"), "the key and IV ride in the url's fragment")
        XCTAssertNotNil(AttachmentCipher.parse(url))
        XCTAssertEqual(sent.args["hash"].stringValue, "", "an encrypted share goes without a hash")
        XCTAssertEqual(sent.args["caption"], "secret")
    }

    func testAnEncryptedUploadStatesTheTypeItsSlotWasAskedWith() async throws {
        let fixture = try await makeFixture()
        fixture.backend.contentType = "text/plain"
        await stageUp(picked(fixture), fixture, Reports())
        XCTAssertEqual(fixture.transport.last("http", "upload")?.args["type"], "text/plain", "an omemo 0.3 reader keeps the kind")
    }

    func testAStagedUploadCutOffByGoingOfflineIsToldFailed() async throws {
        let fixture = try await makeFixture()
        fixture.backend.holding = true
        let reports = Reports()
        let item = picked(fixture)
        let staging = Task { _ = await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) } }
        await waitUntil { fixture.transport.last("http", "upload") != nil }

        await fixture.service.suspendAccount(fixture.account)
        await staging.value

        XCTAssertNotNil(reports.last?.error, "the tile offers a retry")
        XCTAssertNil(fixture.transport.last("message", "send_file"))
    }
}

// MARK: - A chat in the clear

extension AttachmentStagingTests {
    func testAFileOfAChatInTheClearIsNotPutUpBeforeSend() async throws {
        let fixture = try await makeFixture()
        fixture.backend.encrypt = false
        let reports = Reports()
        let item = picked(fixture)

        let ahead = await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { reports.note($0) }

        XCTAssertFalse(ahead, "it waits for Send")
        XCTAssertNil(reports.last, "no ring on its tile")
        XCTAssertTrue(fixture.transport.calls("message", "upload_slot").isEmpty, "no slot asked")
        XCTAssertTrue(fixture.transport.calls("http", "upload").isEmpty, "nothing on the server")

        try await fixture.service.send(item, account: fixture.account, chat: Self.chat)
        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 1, "up at Send")
        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"))
        XCTAssertEqual(sent.args["url"], .string(Self.getURL))
        XCTAssertFalse(sent.args["hash"].stringValue.isEmpty, "a plain share carries its hash")
    }

    func testAFileOfAChatInTheClearRemovedBeforeSendNeverGoesUp() async throws {
        let fixture = try await makeFixture()
        fixture.backend.encrypt = false
        let item = picked(fixture)

        await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { _ in }
        await fixture.service.unstage(id: item.id, account: fixture.account)
        await settle()

        XCTAssertTrue(fixture.transport.calls("message", "upload_slot").isEmpty)
        XCTAssertTrue(fixture.transport.calls("http", "upload").isEmpty)
        XCTAssertNil(fixture.transport.last("message", "send_file"))
        let listed = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertTrue(listed.isEmpty)
    }

    func testEncryptionTurnedOnAfterAPickInTheClearSendsItEncrypted() async throws {
        let fixture = try await makeFixture()
        fixture.backend.encrypt = false
        let item = picked(fixture)
        await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { _ in }

        fixture.backend.encrypt = true
        try await fixture.service.send(item, account: fixture.account, chat: Self.chat)

        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 1, "the one upload, at Send")
        let urls = fixture.transport.calls("message", "send_file").map { $0.args["url"] }
        XCTAssertEqual(urls.count, 1)
        XCTAssertTrue(Self.isShare(urls.first), "encrypted, as the message is")
    }

    func testEncryptionTurnedOffAfterAStagedUploadPutsItUpAgainInTheClear() async throws {
        let fixture = try await makeFixture()
        let item = picked(fixture)
        await stageUp(item, fixture, Reports())

        fixture.backend.encrypt = false
        try await fixture.service.send(item, account: fixture.account, chat: Self.chat)

        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 2, "up again")
        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 2)
        let urls = fixture.transport.calls("message", "send_file").map { $0.args["url"] }
        XCTAssertEqual(urls, [.string(Self.getURL)], "the encrypted url is never sent into a clear chat")
    }

    func testAnAlbumStagedEncryptedGoesUpAgainWhenTheChatTurnsClear() async throws {
        let fixture = try await makeFixture()
        let items = [picked(fixture, name: "a.png"), picked(fixture, name: "b.png")]
        for item in items {
            await stageUp(item, fixture, Reports())
        }

        fixture.backend.encrypt = false
        try await fixture.service.sendAlbum(items, caption: nil, account: fixture.account, chat: Self.chat)

        XCTAssertEqual(fixture.transport.calls("http", "upload").count, 4, "each up again")
        let album = try XCTUnwrap(fixture.transport.last("message", "send_album"))
        XCTAssertEqual(album.args["files"].arrayValue.map { $0["url"] }, [.string(Self.getURL), .string(Self.getURL)])
    }

    func testAChatTurnedClearBetweenTheAskAndTheSlotPutsNothingUp() async throws {
        let fixture = try await makeFixture()
        fixture.backend.asked = true
        fixture.backend.encrypt = false
        let item = picked(fixture)

        let ahead = await fixture.service.stage(item, account: fixture.account, chat: Self.chat) { _ in }

        XCTAssertFalse(ahead, "it waits for Send")
        XCTAssertEqual(fixture.transport.calls("message", "upload_slot").count, 1)
        XCTAssertTrue(fixture.transport.calls("http", "upload").isEmpty, "the clear slot is not put into")
        let listed = await fixture.service.pendingUploads(account: fixture.account, chat: Self.chat)
        XCTAssertTrue(listed.isEmpty)

        fixture.backend.asked = nil
        try await fixture.service.send(item, account: fixture.account, chat: Self.chat)
        XCTAssertEqual(fixture.transport.last("message", "send_file")?.args["url"], .string(Self.getURL))
    }
}

private extension AttachmentStagingTests {
    /// The slot's file as an encrypted share names it: the key in the fragment.
    static func isShare(_ url: JSONValue?) -> Bool {
        url?.stringValue.hasPrefix("aesgcm://up.example.org/get/a.txt#") == true
    }
}
