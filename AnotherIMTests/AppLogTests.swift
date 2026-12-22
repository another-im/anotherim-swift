import XCTest
@testable import AnotherIM

/// Collect logs: off until turned on, its files gone once it is off, and what a line may say
final class AppLogTests: XCTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("logs-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore(process: String = "app", rotateBytes: UInt64 = 3 * 1024 * 1024) -> AppLogStore {
        AppLogStore(process: process, rotateBytes: rotateBytes) { [directory] in directory }
    }

    private func exported(_ store: AppLogStore) async throws -> String? {
        try await store.export().map { try String(contentsOf: $0, encoding: .utf8) }
    }

    func testOffByDefaultAndNothingIsWritten() async throws {
        let store = makeStore()
        XCTAssertFalse(store.isOn)
        AppLogger(store: store).log("[test]", .error, "said while off")
        store.flush()
        let file = try await store.export()
        XCTAssertNil(file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testALineIsKeptWhileOnAndTurningOffDeletesEveryFile() async throws {
        let store = makeStore()
        try await store.setOn(true)
        AppLogger(store: store).log("[test]", .trace, "ready", ["chat": "ann@example.org"])
        let text = try await exported(store)
        XCTAssertTrue(try XCTUnwrap(text).hasSuffix("[app] [TRACE] [test] ready chat=ann@example.org\n"))
        let kept = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertNotNil(kept)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        AppLogger(store: store).log("[test]", .trace, "still in the buffer")
        try await store.setOn(false)
        XCTAssertFalse(store.isOn)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "the buffer is dropped too")
    }

    func testTheSwitchOutlivesTheProcessAndTheExtensionFollowsIt() async throws {
        let app = makeStore()
        let extensionStore = makeStore(process: "nse")
        try await app.setOn(true)
        XCTAssertTrue(makeStore().isOn)
        XCTAssertFalse(extensionStore.isOn, "read when a notification comes")
        extensionStore.readSwitch()
        extensionStore.append("from the extension")
        extensionStore.flush()
        app.append("from the app")
        let text = try await exported(app)
        XCTAssertEqual(text?.split(separator: "\n").count, 2)

        try await app.setOn(false)
        extensionStore.append("the extension has not heard yet")
        extensionStore.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testDeleteKeepsCollecting() async throws {
        let store = makeStore()
        try await store.setOn(true)
        store.append("before")
        _ = try await store.export()
        try await store.clear()
        let none = try await store.export()
        XCTAssertNil(none)
        store.append("after")
        let text = try await exported(store)
        XCTAssertEqual(text?.contains("before"), false)
        XCTAssertEqual(text?.contains("after"), true)
    }

    func testAFileIsRotatedAtItsSizeAndOnlyOneOldOneIsKept() async throws {
        let store = makeStore(rotateBytes: 1000)
        try await store.setOn(true)
        for round in 0 ..< 5 {
            store.append("round \(round) " + String(repeating: "x", count: 1000))
            store.flush()
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".log") }
        XCTAssertEqual(names, ["app.1.log"])
        let text = try await exported(store)
        XCTAssertEqual(text?.contains("round 4"), true)
        XCTAssertEqual(text?.contains("round 3"), false)
    }

    // MARK: - What a line may say

    func testAnErrorIsLoggedByItsKindNeverByItsWords() {
        XCTAssertEqual(AppLogger.code(TackyError.backend("no such message: meet me at nine")), "TackyError.backend")
        XCTAssertEqual(AppLogger.code(AttachmentHTTPError.failed("https://up.example.org/k?sig=1")), "AttachmentHTTPError.failed")
        XCTAssertEqual(AppLogger.code(AttachmentHTTPError.tooLarge), "AttachmentHTTPError.tooLarge")
        XCTAssertEqual(AppLogger.code(XMPPError.from(TackyError.backend("meet me at nine"))), "XMPPError.backend")
        let file = CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/tmp/my diary.pdf"])
        XCTAssertEqual(AppLogger.code(file), "NSCocoaErrorDomain 4")
    }

    func testAReasonIsLoggedOnlyWhenItIsOneWord() {
        XCTAssertEqual(AppLogger.word("remote-server-timeout"), "remote-server-timeout")
        XCTAssertEqual(AppLogger.word(""), "")
        XCTAssertEqual(AppLogger.word("session-accept rejected: a=ice-pwd:secret"), "…")
        XCTAssertEqual(AppLogger.word("busy\nmeet me at nine"), "…")
    }

    func testABackendsFrameIsLoggedWithoutWhatItCarries() async throws {
        let store = makeStore()
        try await store.setOn(true)
        let transport = FakeTransport()
        let backend = TackyBackend(transport: transport, logger: AppLogger(store: store))
        try await backend.start()
        await backend.notify("message", "send", ["to": "ann@example.org", "body": "meet me at nine"])
        let request = Task { try await backend.request("message", "find", ["text": "meet me at nine"]) }
        await waitUntil { transport.sent.count == 2 }
        transport.fail(1, "no such message: meet me at nine")
        _ = try? await request.value
        let text = try await exported(store)
        XCTAssertEqual(text?.contains("method=message.send"), true)
        XCTAssertEqual(text?.contains("request failed method=message.find"), true)
        XCTAssertEqual(text?.contains("nine"), false)
    }

    /// what every log call costs a released app while the switch is off
    func testAStoreThatIsOffBuildsNoLine() {
        let store = makeStore()
        var built = 0
        func line() -> String {
            built += 1
            return "line"
        }
        let calls = 1_000_000
        let took = ContinuousClock().measure {
            for _ in 0 ..< calls { store.append(line()) }
        }
        XCTAssertEqual(built, 0)
        print("a log call while off: \(took / calls)")
    }
}
