import Foundation
import XCTest
@testable import AnotherIM

// The storage generation marker (TACKY-MIGRATION.md, step 5): the old app's
// files go once, and the backend's profile -- accounts and history -- is
// never what is wiped.
final class StorageGenerationTests: XCTestCase {
    private var container: URL!

    override func setUpWithError() throws {
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("storage-generation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: container)
    }

    private func write(_ relative: String) throws {
        let url = container.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: container.appendingPathComponent(relative).path)
    }

    func testTheOldAppsFilesGoOnceAndTheSecondLaunchTouchesNothing() throws {
        try write("anotherim/accounts.sqlite3")
        XCTAssertTrue(try AppSharedPaths.prepareCurrentStorage(container: container))
        XCTAssertFalse(exists("anotherim/accounts.sqlite3"))

        try write("anotherim/attachments/a.bin")
        try write("tacky/another-im-ios/data/store.db")
        XCTAssertFalse(try AppSharedPaths.prepareCurrentStorage(container: container))
        XCTAssertTrue(exists("anotherim/attachments/a.bin"))
        XCTAssertTrue(exists("tacky/another-im-ios/data/store.db"))
    }

    func testAProfileWithDataIsKeptEvenWithoutAMarker() throws {
        try write("tacky/another-im-ios/data/store.db")
        try write("anotherim/attachments/a.bin")
        XCTAssertFalse(try AppSharedPaths.prepareCurrentStorage(container: container))
        XCTAssertTrue(exists("tacky/another-im-ios/data/store.db"))
        XCTAssertTrue(exists("anotherim/attachments/a.bin"))
        // And the marker is there now: the next launch is the ordinary one.
        XCTAssertFalse(try AppSharedPaths.prepareCurrentStorage(container: container))
    }
}
