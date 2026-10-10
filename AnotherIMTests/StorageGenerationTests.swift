import Foundation
import XCTest
@testable import AnotherIM

// The storage generation marker (TACKY-MIGRATION.md, step 5): the old app's
// files go once, and the backend's profile -- accounts and history -- is
// never what is wiped.
final class StorageGenerationTests: XCTestCase {
    /// XCTest makes a fresh instance for every test, so each has its own.
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("storage-generation-\(UUID().uuidString)", isDirectory: true)
    /// The app-group container.
    private var container: URL { root.appendingPathComponent("group", isDirectory: true) }
    /// The app's own Application Support, where the profile lives now.
    private var base: URL { root.appendingPathComponent("private", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ relative: String, in dir: URL? = nil) throws {
        let url = (dir ?? container).appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func exists(_ relative: String, in dir: URL? = nil) -> Bool {
        FileManager.default.fileExists(atPath: (dir ?? container).appendingPathComponent(relative).path)
    }

    private func prepare() throws -> Bool {
        try AppSharedPaths.prepareCurrentStorage(container: container, base: base)
    }

    func testTheOldAppsFilesGoOnceAndTheSecondLaunchTouchesNothing() throws {
        try write("anotherim/accounts.sqlite3")
        XCTAssertTrue(try prepare())
        XCTAssertFalse(exists("anotherim/accounts.sqlite3"))

        try write("anotherim/attachments/a.bin")
        try write("libtacky/another-im-ios/data/store.db", in: base)
        XCTAssertFalse(try prepare())
        XCTAssertTrue(exists("anotherim/attachments/a.bin"))
        XCTAssertTrue(exists("libtacky/another-im-ios/data/store.db", in: base))
    }

    func testAProfileWithDataIsKeptEvenWithoutAMarker() throws {
        try write("libtacky/another-im-ios/data/store.db", in: base)
        try write("anotherim/attachments/a.bin")
        XCTAssertFalse(try prepare())
        XCTAssertTrue(exists("libtacky/another-im-ios/data/store.db", in: base))
        XCTAssertTrue(exists("anotherim/attachments/a.bin"))
        // And the marker is there now: the next launch is the ordinary one.
        XCTAssertFalse(try prepare())
    }

    // Review 2026-09-29, H1: a profile in the app-group container holds its
    // locks there, and iOS kills a suspending app for that. An older build's
    // profile moves to the app's own Application Support, once, and is kept
    // there as this generation's; one already there is never overwritten.
    func testAProfileAnOlderBuildLeftInTheContainerMovesOutOfItOnceAndIsKept() throws {
        try write("tacky/another-im-ios/data/store.db")
        try write("tacky/another-im-ios/config/keyring")
        try write("anotherim/attachments/a.bin")
        XCTAssertFalse(try prepare())
        XCTAssertFalse(exists("tacky"))
        XCTAssertTrue(exists("libtacky/another-im-ios/data/store.db", in: base))
        XCTAssertTrue(exists("libtacky/another-im-ios/config/keyring", in: base))
        XCTAssertTrue(exists("anotherim/attachments/a.bin"))

        try write("tacky/another-im-ios/data/other.db")
        XCTAssertFalse(try AppSharedPaths.moveLegacyProfile(container: container, base: base))
        XCTAssertTrue(exists("tacky/another-im-ios/data/other.db"))
        XCTAssertFalse(exists("libtacky/another-im-ios/data/other.db", in: base))
    }

    // Review 2026-09-29, M3: the PIN slot is bound to a device key that never
    // leaves the phone, so a profile restored from a backup is a store no PIN
    // opens. The profile is kept out of backups.
    func testTheProfileIsKeptOutOfBackups() throws {
        let url = try AppSharedPaths.tackyRootURL(base: base)
        XCTAssertEqual(url, base.appendingPathComponent("libtacky/another-im-ios", isDirectory: true))
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}
