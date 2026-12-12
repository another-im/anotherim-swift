import Foundation
import XCTest
@testable import AnotherIM

final class AttachmentStoreTests: XCTestCase {
    /// a share whose name starts with a dot is found again, not fetched at every launch (audit S6)
    func testAFileNamedWithALeadingDotIsFoundAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try AttachmentStore(rootURL: root)
        let account = try BareJID("ann@example.org")
        try await store.install(data: Data([1, 2]), key: "k", account: account, url: "https://x/.env", name: ".env", mediaType: "text/plain")
        let found = await store.contains(key: "k", account: account)
        XCTAssertTrue(found)
    }

    /// a name longer than a file name may be is cut, its extension kept, and the file is found again
    func testAFileWithAVeryLongNameIsFoundAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try AttachmentStore(rootURL: root)
        let account = try BareJID("ann@example.org")
        let name = String(repeating: "ё", count: 200) + ".pdf"
        let file = try await store.install(data: Data([1, 2]), key: "k", account: account, url: "https://x/a", name: name, mediaType: "application/pdf")
        let found = await store.contains(key: "k", account: account)
        XCTAssertTrue(found)
        XCTAssertEqual(file.pathExtension, "pdf")
        XCTAssertLessThanOrEqual(file.lastPathComponent.utf8.count, AttachmentNaming.nameMaximumBytes)
        XCTAssertEqual(AttachmentNaming.shortened("a.pdf"), "a.pdf")
    }

    /// files a build before the cache was closed under lock kept are given its class once; a file on its
    /// way out sits apart and keeps its own (audit S3)
    func testOldFilesAreClosedOnceAndOutgoingOnesStayApart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try AttachmentStore(rootURL: root)
        let account = try BareJID("ann@example.org")
        let file = try await store.install(data: Data([1, 2]), key: "k", account: account, url: "https://x/a.bin", name: "a.bin", mediaType: "text/plain")
        let outgoing = try await store.outgoingURL(account: account)
        try Data([3]).write(to: outgoing)
        let open = [FileAttributeKey.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try FileManager.default.setAttributes(open, ofItemAtPath: file.path)
        try FileManager.default.setAttributes(open, ofItemAtPath: outgoing.path)

        let raised = await store.raiseProtection()
        XCTAssertTrue(raised)
        XCTAssertEqual(outgoing.deletingLastPathComponent().lastPathComponent, "outgoing")
        XCTAssertNotEqual(outgoing.deletingLastPathComponent(), file.deletingLastPathComponent())
        // the classes themselves are not held here: the simulator keeps none on a file (read back as nil)

        try FileManager.default.setAttributes(open, ofItemAtPath: file.path)
        let again = await store.raiseProtection()
        XCTAssertTrue(again, "once: the mark is kept")
        await store.pruneTemporaryFiles(account: account)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outgoing.path), "a killed upload's copies go as a download's parts do")
        let found = await store.contains(key: "k", account: account)
        XCTAssertTrue(found)
    }
}
