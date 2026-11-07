import Foundation
import XCTest
@testable import AnotherIM

/// What the fake backend does with a request, by `"module method"`: an
/// answer, a refusal in the backend's words, or nothing yet -- the request
/// waits, as a transfer in flight does, for the test to answer it.
private final class TransferBackend: @unchecked Sendable {
    enum Answer {
        case reply(JSONValue)
        case refuse(String)
        case hold
    }

    private let lock = NSLock()
    private var table: [String: @Sendable (FakeTransport.SentFrame) -> Answer] = [:]

    func set(_ method: String, _ answer: @escaping @Sendable (FakeTransport.SentFrame) -> Answer) {
        lock.withLock { table[method] = answer }
    }

    func answer(_ frame: FakeTransport.SentFrame) -> Answer {
        let handler = lock.withLock { table["\(frame.module) \(frame.method)"] }
        return handler?(frame) ?? .reply(.null)
    }
}

/// A `http download` that writes `body` where the backend was told to.
private func writing(_ body: Data, status: Int = 200) -> @Sendable (FakeTransport.SentFrame) -> TransferBackend.Answer {
    { frame in
        let path = frame.args["path"].stringValue
        try? body.write(to: URL(fileURLWithPath: path))
        return .reply(["status": .number(Double(status)), "path": .string(path), "size": .number(Double(body.count)), "url": frame.args["url"]])
    }
}

/// A service over a fake backend and a store of its own, removed after the test.
private struct AttachmentFixture {
    let service: AttachmentService
    let store: AttachmentStore
    let root: URL
    let transport: FakeTransport
    let backend: TransferBackend
    let runtime: XMPPRuntime

    @MainActor
    static func make(
        _ test: XCTestCase,
        policy: AttachmentAutomaticDownloadPolicy = AttachmentAutomaticDownloadPolicy(enabled: true, wifiMaximumByteCount: 1000, cellularMaximumByteCount: 1000)
    ) async throws -> AttachmentFixture {
        let (runtime, transport) = try await makeRuntime()
        let backend = TransferBackend()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch backend.answer(frame) {
            case .reply(let data): transport.answer(token, data)
            case .refuse(let message): transport.fail(token, message)
            case .hold: break
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentServiceTests-\(UUID().uuidString)")
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try AttachmentStore(rootURL: root.appendingPathComponent("store"))
        let service = AttachmentService(runtime: runtime, logger: AppLogger(), store: store, automaticDownloadPolicy: policy)
        return AttachmentFixture(service: service, store: store, root: root, transport: transport, backend: backend, runtime: runtime)
    }

    /// A file of `bytes` beside the store.
    func file(_ name: String, _ bytes: Data = Data("hello".utf8)) throws -> URL {
        let url = root.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }
}

private func loadedFile(_ state: AttachmentState) -> URL? {
    if case .loaded(let url, _) = state { return url }
    return nil
}

private func failure(_ state: AttachmentState) -> String? {
    if case .failed(let text) = state { return text }
    return nil
}

/// `AttachmentService`'s downloads: into the store once, read from it after,
/// an `aesgcm://` share decrypted on the way in, the autofetch policy and
/// its caps, the backend's neutral ends and its failures, and a transfer
/// stopped by a policy change, a suspended account or a lock.
@MainActor
final class AttachmentServiceDownloadTests: XCTestCase {
    private let me = jid("me@example.org")
    private let bob = jid("bob@example.org")

    func testAFileIsFetchedIntoTheStoreOnceAndReadFromItAfter() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("http download", writing(Data("hello".utf8)))
        let row = TackyAttachment(["url": "https://h.example/dir/a.txt", "name": "a.txt", "size": 5])

        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state1 = await fixture.service.state(of: row, account: me)
        let file = try XCTUnwrap(loadedFile(state1))
        XCTAssertEqual(try Data(contentsOf: file), Data("hello".utf8))
        XCTAssertEqual(file.lastPathComponent, "a.txt")
        let download = fixture.transport.args("http", "download")
        XCTAssertEqual(download["url"], "https://h.example/dir/a.txt")
        XCTAssertTrue(download["max_bytes"].isNull, "a tap has no cap")
        XCTAssertTrue(download["auto"].isNull)

        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        XCTAssertEqual(fixture.transport.calls("http", "download").count, 1, "a file in hand answers at once")

        let later = AttachmentService(
            runtime: fixture.runtime, logger: AppLogger(), store: fixture.store,
            automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 0, cellularMaximumByteCount: 0)
        )
        let state2 = await later.state(of: row, account: me)
        XCTAssertEqual(loadedFile(state2)?.path, file.path, "another run reads the store")

        try FileManager.default.removeItem(at: file)
        let gone = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(gone, .notLoaded, "a file removed from under it is not loaded")
    }

    // The row's name is "": the file is kept under the URL's name, not a
    // hidden ".txt" that `AttachmentStore.fileURL` would skip.
    func testANamelessShareIsFoundInTheStoreByTheNextRun() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("http download", writing(Data("hello".utf8)))
        let row = TackyAttachment(["url": "https://h.example/dir/a.txt"])
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let later = AttachmentService(
            runtime: fixture.runtime, logger: AppLogger(), store: fixture.store,
            automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 0, cellularMaximumByteCount: 0)
        )
        let state = await later.state(of: row, account: me)
        XCTAssertEqual(loadedFile(state)?.lastPathComponent, "a.txt")
    }

    func testAPicturesPreviewIsMadeBesideIt() async throws {
        let fixture = try await AttachmentFixture.make(self)
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="))
        fixture.backend.set("http download", writing(png))
        let row = TackyAttachment(["url": "https://h.example/blob", "name": "pic"])

        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        guard case .loaded(let file, let preview) = await fixture.service.state(of: row, account: me) else {
            return XCTFail("not loaded")
        }
        XCTAssertEqual(file.pathExtension, "png", "the name from the bytes' type")
        let previewURL = try XCTUnwrap(preview)
        XCTAssertEqual(previewURL.lastPathComponent, "preview.jpg")
        let stored = await fixture.store.previewURL(key: AttachmentStore.key(for: row.url), account: me)
        XCTAssertEqual(stored, previewURL)
    }

    func testAPictureWithNoTypeIsNamedFromItsBytesNotItsKind() async throws {
        let fixture = try await AttachmentFixture.make(self)
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="))
        fixture.backend.set("http download", writing(png))
        let row = TackyAttachment(["url": "https://h.example/blob", "type": "image"])

        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(loadedFile(state)?.pathExtension, "png")
    }

    func testAnEncryptedShareIsFetchedInItsHTTPSFormAndKeptDecrypted() async throws {
        let fixture = try await AttachmentFixture.make(self)
        let secret = try AttachmentCipher.makeSecret()
        let plaintext = Data("the secret file".utf8)
        fixture.backend.set("http download", writing(try AttachmentCipher.seal(plaintext, secret: secret)))
        let url = AttachmentCipher.shareURL(getURL: "https://h.example/s.txt", secret: secret)
        let row = TackyAttachment(["url": .string(url), "name": "s.txt"])

        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state3 = await fixture.service.state(of: row, account: me)
        let file = try XCTUnwrap(loadedFile(state3))
        XCTAssertEqual(try Data(contentsOf: file), plaintext)
        let download = fixture.transport.args("http", "download")
        XCTAssertEqual(download["url"], "https://h.example/s.txt")
        XCTAssertEqual(download["max_bytes"].int64Value, 256 * 1024 * 1024, "decrypted through memory: capped")
    }

    func testAShareWithAnUnreadableKeyOrTheWrongOneFails() async throws {
        let fixture = try await AttachmentFixture.make(self)
        let noKey = TackyAttachment(["url": "aesgcm://h.example/s.txt#beef"])
        await fixture.service.fetch(noKey, account: me, chat: bob, automatic: false)
        let state4 = await fixture.service.state(of: noKey, account: me)
        XCTAssertNotNil(failure(state4))
        XCTAssertTrue(fixture.transport.calls("http", "download").isEmpty, "nothing fetched for a key we cannot read")

        let secret = try AttachmentCipher.makeSecret()
        fixture.backend.set("http download", writing(try AttachmentCipher.seal(Data("x".utf8), secret: try AttachmentCipher.makeSecret())))
        let wrong = TackyAttachment(["url": .string(AttachmentCipher.shareURL(getURL: "https://h.example/w.txt", secret: secret))])
        await fixture.service.fetch(wrong, account: me, chat: bob, automatic: false)
        let refused = await fixture.service.state(of: wrong, account: me)
        XCTAssertEqual(failure(refused), AttachmentCipher.CipherError.authenticationFailed.localizedDescription)
    }

    func testAnAutomaticFetchNeedsTheSwitchOnAndAFileUnderTheCap() async throws {
        let off = try await AttachmentFixture.make(self, policy: AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 10, cellularMaximumByteCount: 10))
        let row = TackyAttachment(["url": "https://h.example/a.txt"])
        await off.service.fetch(row, account: me, chat: bob, automatic: true)
        XCTAssertTrue(off.transport.calls("http", "download").isEmpty, "the switch is off")

        let on = try await AttachmentFixture.make(self, policy: AttachmentAutomaticDownloadPolicy(enabled: true, wifiMaximumByteCount: 10, cellularMaximumByteCount: 10))
        on.backend.set("http download", writing(Data("hi".utf8)))
        await on.service.fetch(TackyAttachment(["url": "https://h.example/big.txt", "size": 11]), account: me, chat: bob, automatic: true)
        XCTAssertTrue(on.transport.calls("http", "download").isEmpty, "over the cap")
        await on.service.fetch(row, account: me, chat: bob, automatic: true)
        let download = on.transport.args("http", "download")
        XCTAssertEqual(download["max_bytes"].intValue, 10, "a size not known: the backend holds the cap")
        XCTAssertEqual(download["auto"].intValue, 1)
    }

    func testTheCapAndTheDomainRuleEndAnAutomaticFetchQuietlyAndATapLoudly() async throws {
        let fixture = try await AttachmentFixture.make(self)
        let row = TackyAttachment(["url": "https://elsewhere.example/a.txt"])
        for reason in ["too large", "autofetch refused: elsewhere.example", "cancelled"] {
            fixture.backend.set("http download") { _ in .refuse(reason) }
            await fixture.service.fetch(row, account: me, chat: bob, automatic: true)
            let state = await fixture.service.state(of: row, account: me)
            XCTAssertEqual(state, .notLoaded, reason)
        }
        fixture.backend.set("http download") { _ in .refuse("too large") }
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state5 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(failure(state5), AttachmentHTTPError.tooLarge.localizedDescription)
        fixture.backend.set("http download") { _ in .refuse("redirect refused: https://x") }
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state6 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(failure(state6), AttachmentHTTPError.refused.localizedDescription)
        fixture.backend.set("http download") { _ in .refuse("stalled") }
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state7 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(failure(state7), "stalled", "the backend's own words")
    }

    func testAStatusOutsideTwoHundredIsABadAnswer() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("http download") { _ in .reply(["status": 404, "path": "", "size": 0, "url": "https://h.example/a"]) }
        let row = TackyAttachment(["url": "https://h.example/a"])
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state8 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(failure(state8), AttachmentHTTPError.invalidResponse.localizedDescription)
    }

    func testProgressIsReportedByTheTransfersIdAsItComes() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("http download") { _ in .hold }
        let events = Collected(await fixture.service.events())
        defer { events.stop() }
        let row = TackyAttachment(["url": "https://h.example/a.txt"])
        let fetch = Task { await fixture.service.fetch(row, account: me, chat: bob, automatic: false) }
        await waitUntil { fixture.transport.last("http", "download") != nil }
        let frame = try XCTUnwrap(fixture.transport.last("http", "download"))
        let id = frame.args["id"]

        fixture.transport.emit("http", "Progress", ["id": "someone-else", "loaded": 1, "total": 2])
        fixture.transport.emit("http", "Progress", ["id": id, "loaded": 0, "total": 0])
        fixture.transport.emit("http", "Progress", ["id": id, "loaded": 50, "total": 100])
        await waitUntil { @MainActor in events.values.contains { $0.state == .loading(fraction: 0.5) } }
        fixture.transport.emit("http", "Progress", ["id": id, "loaded": 51, "total": 100])
        await settle()
        XCTAssertFalse(events.values.contains { $0.state == .loading(fraction: 0.51) }, "a step under 2% is not worth a redraw")

        let path = frame.args["path"].stringValue
        try Data("hello".utf8).write(to: URL(fileURLWithPath: path))
        fixture.transport.answer(try XCTUnwrap(frame.token), ["status": 200, "path": .string(path), "size": 5, "url": frame.args["url"]])
        await fetch.value
        let state9 = await fixture.service.state(of: row, account: me)
        XCTAssertNotNil(loadedFile(state9))
        XCTAssertEqual(events.values.first?.state, .loading(fraction: 0))
    }

    func testTurningTheSwitchOffOrMovingToASmallerCapStopsTheAutomaticFetches() async throws {
        let fixture = try await AttachmentFixture.make(
            self, policy: AttachmentAutomaticDownloadPolicy(enabled: true, wifiMaximumByteCount: 1000, cellularMaximumByteCount: 100)
        )
        fixture.backend.set("http download") { _ in .hold }
        await fixture.service.setAutomaticDownloadNetwork(.wifi)
        let row = TackyAttachment(["url": "https://h.example/a.txt", "size": 500])
        await fixture.service.autoFetchIfAllowed(TackyMessage(["is_outgoing": true, "content": ["type": "media", "attachments": [["url": "https://h.example/a.txt", "size": 500]]]]), account: me, chat: bob, isContact: false)
        await waitUntil { fixture.transport.last("http", "download") != nil }
        let state10 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(state10, .loading(fraction: 0))

        await fixture.service.setAutomaticDownloadNetwork(.wifi)
        await fixture.service.setAutomaticDownloadNetwork(.cellular)
        let state11 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(state11, .notLoaded, "the cellular cap is smaller")
        await waitUntil { fixture.transport.last("http", "cancel") != nil }
        XCTAssertEqual(fixture.transport.args("http", "cancel")["id"], fixture.transport.args("http", "download")["id"])

        let manual = TackyAttachment(["url": "https://h.example/b.txt"])
        let tap = Task { await fixture.service.fetch(manual, account: me, chat: bob, automatic: false) }
        await waitUntil { fixture.transport.calls("http", "download").count == 2 }
        await fixture.service.setAutomaticDownloadPolicy(AttachmentAutomaticDownloadPolicy(enabled: true, wifiMaximumByteCount: 1000, cellularMaximumByteCount: 100))
        await fixture.service.setAutomaticDownloadPolicy(AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 1000, cellularMaximumByteCount: 100))
        let state12 = await fixture.service.state(of: manual, account: me)
        XCTAssertEqual(state12, .loading(fraction: 0), "a fetch the reader asked for goes on")
        fixture.transport.fail(try XCTUnwrap(fixture.transport.last("http", "download")?.token), "cancelled")
        await tap.value
    }

    func testASuspendedAccountStopsItsDownloadsAndFetchesNothingUntilResumed() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("http download") { _ in .hold }
        let row = TackyAttachment(["url": "https://h.example/a.txt"])
        let fetch = Task { await fixture.service.fetch(row, account: me, chat: bob, automatic: false) }
        await waitUntil { fixture.transport.last("http", "download") != nil }

        await fixture.service.suspendAccount(me)
        await fetch.value
        let state13 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(state13, .notLoaded)
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        XCTAssertEqual(fixture.transport.calls("http", "download").count, 1, "nothing for a suspended account")

        let leftover = try await fixture.store.temporaryURL(account: me)
        try Data("part".utf8).write(to: leftover)
        await fixture.service.resumeAccount(me)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path), "a killed download's .part goes")
        fixture.backend.set("http download", writing(Data("hello".utf8)))
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state14 = await fixture.service.state(of: row, account: me)
        XCTAssertNotNil(loadedFile(state14))
    }

    func testARemovedAccountOrALockedStoreForgetsWhatWasKnown() async throws {
        let fixture = try await AttachmentFixture.make(self)
        await fixture.service.start()
        await fixture.service.start()
        fixture.backend.set("http download", writing(Data("hello".utf8)))
        let row = TackyAttachment(["url": "https://h.example/a.txt"])
        await fixture.service.fetch(row, account: me, chat: bob, automatic: false)
        let state15 = await fixture.service.state(of: row, account: me)
        let file = try XCTUnwrap(loadedFile(state15))

        fixture.backend.set("http download") { _ in .hold }
        let other = TackyAttachment(["url": "https://h.example/b.txt"])
        let fetch = Task { await fixture.service.fetch(other, account: me, chat: bob, automatic: false) }
        await waitUntil { fixture.transport.calls("http", "download").count == 2 }
        fixture.transport.emit("storage", "Locked", ["reason": "manual"])
        await fetch.value
        let state16 = await fixture.service.state(of: other, account: me)
        XCTAssertEqual(state16, .notLoaded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the files stay under data protection")

        fixture.transport.emit("account", "Removed", acc: me.rawValue)
        await waitUntil { !FileManager.default.fileExists(atPath: file.path) }
        let state17 = await fixture.service.state(of: row, account: me)
        XCTAssertEqual(state17, .notLoaded)
    }
}

/// `AttachmentService`'s uploads: an encrypted share sealed before it goes
/// up and kept here in the clear, a slot the app will not use, a file over
/// the slot's limit, picked bytes, the PUT's progress and status, an album
/// with a failure in it, and an upload stopped by a lock or a cancel.
@MainActor
final class AttachmentServiceUploadTests: XCTestCase {
    private let me = jid("me@example.org")
    private let chat = "bob@example.org"

    private nonisolated static func slot(encrypt: Bool = false, put: String = "https://up.example.org/put/a.txt", maxSize: Int = 0, headers: [JSONValue] = []) -> JSONValue {
        [
            "put_url": .string(put), "get_url": "https://up.example.org/get/a.txt",
            "headers": .array(headers), "max_file_size": .number(Double(maxSize)), "encrypt": .bool(encrypt)
        ]
    }

    private nonisolated static let accepted: JSONValue = ["status": 201, "body": "", "url": "https://up.example.org/put/a.txt"]

    func testAnEncryptedShareGoesUpSealedAndIsKeptHereInTheClear() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in .reply(Self.slot(encrypt: true)) }
        let uploaded = LockedData()
        fixture.backend.set("http upload") { frame in
            uploaded.value = (try? Data(contentsOf: URL(fileURLWithPath: frame.args["path"].stringValue))) ?? Data()
            return .reply(Self.accepted)
        }
        let file = try fixture.file("a.txt")

        try await fixture.service.send(try PickedAttachment.file(file, temporary: false), account: me, chat: chat)
        let asked = fixture.transport.args("message", "upload_slot")["name"].stringValue
        XCTAssertNotEqual(asked, "a.txt", "#16: the slot is asked under a name of its own")
        XCTAssertTrue(asked.hasSuffix(".txt"))
        XCTAssertEqual(fixture.transport.args("message", "send_file")["name"].stringValue, "a.txt", "the share says the real one")
        let put = fixture.transport.args("http", "upload")
        XCTAssertEqual(put["type"], "application/octet-stream", "ciphertext is opaque")
        XCTAssertEqual(uploaded.value.count, 5 + AttachmentShareSecret.tagByteCount)
        let sent = fixture.transport.args("message", "send_file")
        let share = sent["url"].stringValue
        let parsed = try XCTUnwrap(AttachmentCipher.parse(share))
        XCTAssertEqual(parsed.httpsURL.absoluteString, "https://up.example.org/get/a.txt")
        XCTAssertEqual(try AttachmentCipher.open(uploaded.value, secret: parsed.secret), Data("hello".utf8))
        XCTAssertTrue(sent["hash"].isNull, "an encrypted share goes without a hash")
        XCTAssertEqual(sent["thumb"].stringValue, "", "and without a thumbnail in the clear")

        let keptState = await fixture.service.state(of: TackyAttachment(["url": .string(share)]), account: me)
        let kept = try XCTUnwrap(loadedFile(keptState))
        XCTAssertEqual(try Data(contentsOf: kept), Data("hello".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "not the app's own copy: it stays")
    }

    func testPickedBytesGoUpFromATemporaryFileWithTheSlotsHeadersButOurType() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in
            .reply(Self.slot(headers: ["Authorization", "Bearer t", "content-type", "text/evil"]))
        }
        fixture.backend.set("http upload") { _ in .reply(["status": 200, "body": "", "url": ""]) }
        let picked = PickedAttachment(source: .data(Data("bytes".utf8)), name: "b.txt", mime: "text/plain", size: 5)

        try await fixture.service.send(picked, account: me, chat: chat)
        let put = fixture.transport.args("http", "upload")
        XCTAssertEqual(put["headers"], ["Authorization": "Bearer t"], "the slot's Content-Type is not ours to send")
        XCTAssertEqual(put["type"], "text/plain")
        XCTAssertNotNil(fixture.transport.last("message", "send_file"), "a 200 is as good as a 201")
    }

    func testASlotThatIsNotPlainHTTPSIsRefusedAndTheUploadStaysToRetry() async throws {
        let fixture = try await AttachmentFixture.make(self)
        let events = Collected(await fixture.service.events())
        defer { events.stop() }
        for put in ["http://up.example.org/put", "https://user:pw@up.example.org/put", "https://up.example.org/put#x", "https://"] {
            fixture.backend.set("message upload_slot") { _ in .reply(Self.slot(put: put)) }
            let picked = try PickedAttachment.file(try fixture.file("a.txt"), temporary: false)
            do {
                try await fixture.service.send(picked, account: me, chat: chat)
                XCTFail("sent through \(put)")
            } catch {
                XCTAssertEqual(error as? AttachmentHTTPError, .invalidResponse, put)
            }
        }
        XCTAssertNil(fixture.transport.last("http", "upload"))
        XCTAssertTrue(events.values.contains { $0.upload?.error == AttachmentHTTPError.invalidResponse.localizedDescription })
    }

    func testAFileOverTheSlotsLimitOrAPUTRefusedFails() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in .reply(Self.slot(encrypt: true, maxSize: 10)) }
        let picked = try PickedAttachment.file(try fixture.file("a.txt"), temporary: false)
        do {
            try await fixture.service.send(picked, account: me, chat: chat)
            XCTFail("five bytes and a tag are over ten")
        } catch {
            XCTAssertEqual(error as? AttachmentHTTPError, .tooLarge)
        }

        fixture.backend.set("message upload_slot") { _ in .reply(Self.slot()) }
        fixture.backend.set("http upload") { _ in .reply(["status": 500, "body": "", "url": ""]) }
        do {
            try await fixture.service.send(try PickedAttachment.file(try fixture.file("b.txt"), temporary: false), account: me, chat: chat)
            XCTFail("a 500 is not an upload")
        } catch {
            XCTAssertEqual(error as? AttachmentHTTPError, .invalidResponse)
        }
        XCTAssertNil(fixture.transport.last("message", "send_file"))
    }

    func testThePUTsProgressIsTheUploadsFraction() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in .reply(Self.slot()) }
        fixture.backend.set("http upload") { _ in .hold }
        let events = Collected(await fixture.service.events())
        defer { events.stop() }
        let picked = try PickedAttachment.file(try fixture.file("a.txt"), temporary: false)
        let send = Task { try await fixture.service.send(picked, account: me, chat: chat) }
        await waitUntil { fixture.transport.last("http", "upload") != nil }
        let frame = try XCTUnwrap(fixture.transport.last("http", "upload"))

        fixture.transport.emit("http", "Progress", ["id": frame.args["id"], "loaded": 1, "total": 4])
        await waitUntil { @MainActor in events.values.contains { $0.upload?.fraction == 0.25 } }
        fixture.transport.emit("http", "Progress", ["id": frame.args["id"], "loaded": 26, "total": 100])
        fixture.transport.answer(try XCTUnwrap(frame.token), Self.accepted)
        try await send.value
        XCTAssertEqual(events.values.last?.upload?.finished, true)
        XCTAssertFalse(events.values.contains { $0.upload?.fraction == 0.26 }, "a step under 2% is not worth a redraw")
    }

    func testAnAlbumSendsWhatWentUpAndThrowsTheFirstFailure() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { frame in
            // The slot is asked under a name of its own: b.png is told by its size.
            frame.args["size"].intValue == 6 ? .refuse("quota") : .reply(Self.slot())
        }
        fixture.backend.set("http upload") { _ in .reply(Self.accepted) }
        let file = try fixture.file("a.txt")
        let pictures = ["a.png", "b.png"].map { PickedAttachment(source: .file(file), name: $0, mime: "image/png", size: $0 == "b.png" ? 6 : 5) }

        do {
            try await fixture.service.sendAlbum(pictures, caption: "trip", account: me, chat: chat)
            XCTFail("b.png did not go")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("quota"))
        }
        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"), "one went: a plain share")
        XCTAssertEqual(sent.args["name"], "a.png")
        XCTAssertEqual(sent.args["caption"], "trip")
        XCTAssertNil(fixture.transport.last("message", "send_album"))
    }

    func testAnAlbumOfWhichNothingWentSendsNothing() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in .refuse("quota") }
        let file = try fixture.file("a.txt")
        let pictures = ["a.png", "b.png"].map { PickedAttachment(source: .file(file), name: $0, mime: "image/png", size: 5) }
        do {
            try await fixture.service.sendAlbum(pictures, caption: "trip", account: me, chat: chat)
            XCTFail("nothing went")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("quota"))
        }
        XCTAssertNil(fixture.transport.last("message", "send_file"))
        XCTAssertNil(fixture.transport.last("message", "send_album"))
    }

    func testASuspendedAccountSendsNothing() async throws {
        let fixture = try await AttachmentFixture.make(self)
        await fixture.service.suspendAccount(me)
        let picked = PickedAttachment(source: .data(Data("x".utf8)), name: "x.txt", mime: "text/plain", size: 1)
        do {
            try await fixture.service.send(picked, account: me, chat: chat)
            XCTFail("sent while offline")
        } catch {
            XCTAssertEqual(error as? XMPPError, .offline)
        }
        do {
            try await fixture.service.sendAlbum([picked], caption: nil, account: me, chat: chat)
            XCTFail("sent while offline")
        } catch {
            XCTAssertEqual(error as? XMPPError, .offline)
        }
    }

    func testALockStopsAnUploadAndDropsItsRow() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in .reply(Self.slot()) }
        fixture.backend.set("http upload") { _ in .hold }
        let events = Collected(await fixture.service.events())
        defer { events.stop() }
        let file = try fixture.file("note.m4a")
        let send = Task { try await fixture.service.sendVoiceNote(fileURL: file, durationMilliseconds: 900, account: me, chat: chat) }
        await waitUntil { fixture.transport.last("http", "upload") != nil }

        await fixture.service.lock()
        do {
            try await send.value
            XCTFail("the upload went on")
        } catch {}
        XCTAssertEqual(events.values.last?.upload?.finished, true, "the row leaves the list")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the app's own recording goes with it")
        XCTAssertNotNil(fixture.transport.last("http", "cancel"))
        XCTAssertNil(fixture.transport.last("message", "send_file"))
    }

    func testCancellingTheSendStopsThePUTAndKeepsTheRowToRetry() async throws {
        let fixture = try await AttachmentFixture.make(self)
        fixture.backend.set("message upload_slot") { _ in .reply(Self.slot()) }
        fixture.backend.set("http upload") { _ in .hold }
        let events = Collected(await fixture.service.events())
        defer { events.stop() }
        let picked = try PickedAttachment.file(try fixture.file("a.txt"), temporary: false)
        let send = Task { try await fixture.service.send(picked, account: me, chat: chat) }
        await waitUntil { fixture.transport.last("http", "upload") != nil }

        send.cancel()
        do {
            try await send.value
            XCTFail("the upload went on")
        } catch {}
        await waitUntil { fixture.transport.last("http", "cancel") != nil }
        XCTAssertNotNil(events.values.last?.upload?.error, "a failed row, for a retry")
        XCTAssertNil(fixture.transport.last("message", "send_file"))
    }
}

/// The bytes a `@Sendable` answer saw.
private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = Data()

    var value: Data {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// A JID the test spells right.
private func jid(_ raw: String) -> BareJID {
    guard let jid = try? BareJID(raw) else { preconditionFailure("not a JID: \(raw)") }
    return jid
}
