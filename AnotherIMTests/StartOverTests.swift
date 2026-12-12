import Foundation
import XCTest
@testable import AnotherIM

/// Start over leaves none of the store's copies beside it (audit S2).
final class StartOverTests: XCTestCase {
    func testTheLocalCopiesGoWithTheStore() throws {
        let avatars = try AppSharedPaths.applicationSupportURL().appendingPathComponent("avatars", isDirectory: true)
        try FileManager.default.createDirectory(at: avatars, withIntermediateDirectories: true)
        let avatar = avatars.appendingPathComponent("startover-test")
        try Data([1]).write(to: avatar)
        let attachment = try AppSharedPaths.attachmentsRootURL().appendingPathComponent("startover-test")
        try Data([1]).write(to: attachment)
        XCTAssertTrue(FileManager.default.fileExists(atPath: avatar.path))
        AppEnvironment.eraseLocalCopies()
        XCTAssertFalse(FileManager.default.fileExists(atPath: avatar.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachment.path))
    }

    /// a restore's copy that a kill left in tmp goes at the next start (audit S7)
    func testALeftoverRestoreCopyGoes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data([1]).write(to: directory.appendingPathComponent("restore-x.backup"))
        try Data([1]).write(to: directory.appendingPathComponent("other"))
        AppEnvironment.removeLeftoverRestoreCopies(in: directory)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["other"])
    }
}
