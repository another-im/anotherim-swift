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
}
