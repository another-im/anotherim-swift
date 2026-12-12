import Foundation
import UIKit
import XCTest
@testable import AnotherIM

/// The cache of downloaded files is closed while the phone is locked (audit S3): what a lock does to a download.
final class AttachmentLockTests: XCTestCase {
    private struct Fixture: Sendable {
        let service: AttachmentService
        let transport: FakeTransport
        let holds: Held
        let account: BareJID
        let attachment: TackyAttachment
        let store: URL
    }

    /// a download asked of the backend waits here while `holding`, else it lands at once
    private final class Held: @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: [JSONValue] = []
        private var holds = true

        var holding: Bool {
            get { lock.withLock { holds } }
            set { lock.withLock { holds = newValue } }
        }

        func add(_ token: JSONValue) {
            lock.withLock { tokens.append(token) }
        }

        func take() -> [JSONValue] {
            lock.withLock {
                defer { tokens = [] }
                return tokens
            }
        }
    }

    private func makeFixture() async throws -> Fixture {
        let (runtime, transport) = try await makeRuntime()
        let holds = Held()
        transport.onSend = { [weak transport] frame in
            guard let transport, frame.module == "http" else { return }
            if frame.method == "cancel" {
                for token in holds.take() {
                    transport.fail(token, "cancelled")
                }
                return
            }
            guard frame.method == "download", let token = frame.token else { return }
            if holds.holding {
                holds.add(token)
                return
            }
            let path = frame.args["path"].stringValue
            FileManager.default.createFile(atPath: path, contents: Data([1, 2]))
            transport.answer(token, ["status": 200, "size": 2, "path": .string(path)])
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentLockTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let service = AttachmentService(
            runtime: runtime,
            logger: AppLogger(),
            store: try AttachmentStore(rootURL: root),
            automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 0, cellularMaximumByteCount: 0)
        )
        let file: JSONValue = ["url": "https://up.example/a.bin", "mime": "application/octet-stream", "type": "file", "name": "a.bin"]
        let message = TackyMessage(["timestamp": 1, "id": "m1", "from_jid": "lena@example.org", "content": ["type": "media", "body": "", "attachments": [file]]])
        return Fixture(
            service: service, transport: transport, holds: holds, account: try BareJID("ann@example.org"),
            attachment: try XCTUnwrap(message.attachments.first), store: root
        )
    }

    private func parts(_ fixture: Fixture) -> [String] {
        let files = FileManager.default.enumerator(at: fixture.store, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { $0.pathExtension == "part" }.map(\.lastPathComponent)
    }

    private static func isLoaded(_ fixture: Fixture) async -> Bool {
        if case .loaded = await fixture.service.state(of: fixture.attachment, account: fixture.account) { return true }
        return false
    }

    func testADownloadTheLockCatchesGoesOnAndLandsOnUnlock() async throws {
        let fixture = try await makeFixture()
        let (service, transport) = (fixture.service, fixture.transport)
        let asked = Task { await service.fetch(fixture.attachment, account: fixture.account, chat: fixture.account, automatic: false) }
        await waitUntil { transport.calls("http", "download").count == 1 }

        await service.setDeviceLocked(true)
        XCTAssertTrue(transport.calls("http", "cancel").isEmpty, "the transfer goes on")
        let path = try XCTUnwrap(transport.calls("http", "download").first).args["path"].stringValue
        XCTAssertTrue(path.contains("/outgoing/"), "outside the closed cache")
        FileManager.default.createFile(atPath: path, contents: Data([1, 2]))
        for token in fixture.holds.take() {
            transport.answer(token, ["status": 200, "size": 2, "path": .string(path)])
        }
        await settle()
        let loaded = await Self.isLoaded(fixture)
        XCTAssertFalse(loaded, "nothing lands in the cache while it is closed")

        await service.setDeviceLocked(false)
        await asked.value
        await waitUntil { await Self.isLoaded(fixture) }
        XCTAssertEqual(transport.calls("http", "download").count, 1, "not asked for twice")
        await settle()
        XCTAssertEqual(parts(fixture), [], "no part is left")
    }

    func testAFileAskedForWhileLockedWaitsForTheUnlock() async throws {
        let fixture = try await makeFixture()
        let (service, transport) = (fixture.service, fixture.transport)
        fixture.holds.holding = false
        await service.setDeviceLocked(true)
        await service.fetch(fixture.attachment, account: fixture.account, chat: fixture.account, automatic: false)
        await settle()
        XCTAssertTrue(transport.calls("http", "download").isEmpty, "nothing is written to a closed cache")
        let state = await service.state(of: fixture.attachment, account: fixture.account)
        XCTAssertEqual(state, .notLoaded)

        await service.setDeviceLocked(false)
        await waitUntil { await Self.isLoaded(fixture) }
        XCTAssertEqual(transport.calls("http", "download").count, 1)
    }

    func testAFileCancelledWhileLockedDoesNotComeBack() async throws {
        let fixture = try await makeFixture()
        let (service, transport) = (fixture.service, fixture.transport)
        fixture.holds.holding = false
        await service.setDeviceLocked(true)
        await service.fetch(fixture.attachment, account: fixture.account, chat: fixture.account, automatic: false)
        await service.cancel(fixture.attachment, account: fixture.account)
        await service.setDeviceLocked(false)
        await settle()
        XCTAssertTrue(transport.calls("http", "download").isEmpty)
    }
}

extension AttachmentLockTests {
    /// the app tells the cache of the phone's lock and unlock, so a download the lock catches lands on unlock
    @MainActor
    func testTheAppTellsTheCacheOfTheLockAndTheUnlock() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let service = try env.attachmentService()
        NotificationCenter.default.post(name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        await waitUntil { await service.isDeviceLocked }
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await waitUntil { await !service.isDeviceLocked }
        let locked = await service.isDeviceLocked
        XCTAssertFalse(locked)
        withExtendedLifetime(env) {}
    }
}
