import Foundation
import XCTest
@testable import AnotherIM

/// The attachment cache on disk: one directory per file keyed by its
/// `https://` URL with the fragment off, so an `aesgcm://` share and every
/// message quoting the same file hold one copy; a new copy replaces the old.
final class AttachmentStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentStoreTests-\(UUID().uuidString)")

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func testAShareAndItsHTTPSFormAndAFragmentShareOneKey() {
        let plain = AttachmentStore.key(for: "https://h.example/f/a.png")
        XCTAssertEqual(AttachmentStore.key(for: "https://h.example/f/a.png#frag"), plain)
        XCTAssertEqual(AttachmentStore.key(for: "AESGCM://h.example/f/a.png#00ff"), plain)
        XCTAssertNotEqual(AttachmentStore.key(for: "https://h.example/f/b.png"), plain)
    }

    func testAFileIsFoundOnceInstalledAndANewCopyReplacesIt() async throws {
        let store = try AttachmentStore(rootURL: root)
        let account = try BareJID("me@example.org")
        let key = AttachmentStore.key(for: "https://h.example/a.txt")
        let none = await store.fileURL(key: key, account: account)
        XCTAssertNil(none)
        let noPreview = await store.previewURL(key: key, account: account)
        XCTAssertNil(noPreview)

        let first = try await store.temporaryURL(account: account)
        XCTAssertEqual(first.pathExtension, "part")
        try Data("one".utf8).write(to: first)
        try await store.install(fileAt: first, key: key, account: account, url: "https://h.example/a.txt", name: "a.txt", mediaType: "text/plain")
        let second = try await store.temporaryURL(account: account)
        try Data("two".utf8).write(to: second)
        let installed = try await store.install(fileAt: second, key: key, account: account, url: "https://h.example/a.txt", name: "../b.txt", mediaType: "text/plain")
        XCTAssertEqual(installed.lastPathComponent, "b.txt", "a name cannot climb out")

        let newest = await store.fileURL(key: key, account: account)
        let found = try XCTUnwrap(newest)
        XCTAssertEqual(found.lastPathComponent, "b.txt", "one copy, the newest")
        XCTAssertEqual(try Data(contentsOf: found), Data("two".utf8))
        try await store.installPreview(Data([0xFF]), key: key, account: account)
        let preview = await store.previewURL(key: key, account: account)
        XCTAssertEqual(preview?.lastPathComponent, "preview.jpg")

        await store.removeAccount(account)
        let removed = await store.fileURL(key: key, account: account)
        XCTAssertNil(removed)
    }
}
