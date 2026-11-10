import Foundation
import XCTest
@testable import AnotherIM

/// "Back up…" (anotherim-js views/backup-sheet.ts): the passphrase typed
/// twice for a sealed file and none for a document, the dated name, the
/// `storage export` frame for each format, and the file kept only while the
/// sheet is.
@MainActor
final class BackupExportTests: XCTestCase {
    private func makeModel(
        _ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue? = { _ in ["accounts": ["me@example.org"], "bytes": 2048] }
    ) async throws -> (BackupExportModel, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(reply)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        return (BackupExportModel(api: TackyAPI(backend: backend), now: { date }), transport)
    }

    func testASealedBackupWantsThePassphraseTwice() async throws {
        let (model, _) = try await makeModel()
        XCTAssertFalse(model.canBackUp)
        model.passphrase = "correct horse"
        XCTAssertFalse(model.canBackUp)
        XCTAssertFalse(model.mismatch)
        model.confirmation = "correct"
        XCTAssertTrue(model.mismatch)
        XCTAssertFalse(model.canBackUp)
        model.confirmation = "correct horse"
        XCTAssertFalse(model.mismatch)
        XCTAssertTrue(model.canBackUp)
    }

    func testAPortableDocumentNeedsNoPassphrase() async throws {
        let (model, _) = try await makeModel()
        model.format = .plain
        model.confirmation = "typed before the switch"
        XCTAssertFalse(model.mismatch)
        XCTAssertTrue(model.canBackUp)
    }

    func testTheFileIsNamedByTheDayAndTheFormat() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let date = Date(timeIntervalSince1970: 1_758_585_600) // 2025-09-23 00:00 UTC
        XCTAssertEqual(BackupExportModel.fileName(on: date, format: .sealed, calendar: calendar), "another-im-2025-09-23.aimbak")
        XCTAssertEqual(BackupExportModel.fileName(on: date, format: .plain, calendar: calendar), "another-im-2025-09-23.xml")
    }

    func testASealedExportSendsThePassphraseAndKeepsTheFileUntilDiscarded() async throws {
        let (model, transport) = try await makeModel { frame in
            // The backend writes the file where it was told to.
            let path = frame.args["path"].stringValue
            FileManager.default.createFile(atPath: path, contents: Data("sealed".utf8))
            return ["accounts": ["me@example.org"], "bytes": 6]
        }
        model.passphrase = "pass"
        model.confirmation = "pass"
        let done = await model.backUp()
        XCTAssertTrue(done)

        let frame = try XCTUnwrap(transport.last("storage", "export"))
        let path = frame.args["path"].stringValue
        XCTAssertEqual(frame.args, ["path": .string(path), "format": "sealed", "passphrase": "pass"])
        XCTAssertTrue(path.hasSuffix(BackupExportModel.fileName(on: Date(timeIntervalSince1970: 1_790_000_000), format: .sealed)))
        XCTAssertEqual(model.result?.accounts, ["me@example.org"])
        XCTAssertEqual(model.file?.path, path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        model.discard()
        XCTAssertNil(model.file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: (path as NSString).deletingLastPathComponent))
    }

    func testAPortableExportLeavesThePasswordsOutOnlyWhenAsked() async throws {
        let (model, transport) = try await makeModel()
        model.format = .plain
        model.passphrase = "never sent"
        await model.backUp()
        var args = try XCTUnwrap(transport.last("storage", "export")).args
        XCTAssertEqual(args["format"], "plain")
        XCTAssertTrue(args["passphrase"].isNull)
        XCTAssertTrue(args["passwords"].isNull)
        model.discard()

        model.passwords = false
        await model.backUp()
        args = try XCTUnwrap(transport.last("storage", "export")).args
        XCTAssertEqual(args["passwords"], .number(0))
        model.discard()
    }

    func testARefusedExportSaysWhyAndLeavesNoFile() async throws {
        let transport = FakeTransport()
        let backend = TackyBackend(transport: transport, logger: AppLogger())
        try await backend.start()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "storage export: the disk is full")
        }
        let model = BackupExportModel(api: TackyAPI(backend: backend))
        model.passphrase = "p"
        model.confirmation = "p"
        let done = await model.backUp()
        XCTAssertFalse(done)
        XCTAssertFalse(model.error.isEmpty)
        XCTAssertNil(model.file)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.busy)
    }

    func testABackupLeftBehindIsSweptAndNothingElse() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let staged = directory.appendingPathComponent("\(BackupExportModel.stagingPrefix)\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data("<xml/>".utf8).write(to: staged.appendingPathComponent("another-im-2026-11-10.xml"))
        let restore = directory.appendingPathComponent("restore-1.aimbak")
        try Data("x".utf8).write(to: restore)

        BackupExportModel.sweepStaged(in: directory)
        XCTAssertFalse(manager.fileExists(atPath: staged.path))
        XCTAssertTrue(manager.fileExists(atPath: restore.path))
    }
}
