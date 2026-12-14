import Foundation
import XCTest
@testable import AnotherIM

/// Where Save puts a file on each platform: Photos on the phone, a folder through the save panel on the mac.
@MainActor
final class AttachmentSaveRouteTests: XCTestCase {
    func testOnTheMacEveryFileGoesToAFolderAndOnThePhonePicturesGoToPhotos() {
        XCTAssertEqual(AttachmentSaveRoute.of(isMedia: true, isMac: true), .folder)
        XCTAssertEqual(AttachmentSaveRoute.of(isMedia: false, isMac: true), .folder)
        XCTAssertEqual(AttachmentSaveRoute.of(isMedia: true, isMac: false), .photos)
        XCTAssertEqual(AttachmentSaveRoute.of(isMedia: false, isMac: false), .share)
    }

    func testSaveInAFilesMenuTakesThePlatformsRoute() throws {
        let photo = attachment("cat.jpg", mime: "image/jpeg")
        let document = attachment("notes.pdf", mime: "application/pdf")
        var saved: [URL] = []
        var shared: [URL] = []
        for item in [photo, document] {
            let file = URL(filePath: "/tmp/" + item.name)
            let acts = ChatAttachmentActions.items(
                item, state: .loaded(fileURL: file, previewURL: nil), open: nil, fetch: {}, cancel: {},
                save: { saved.append($0) }, share: { shared.append($0) }, remove: {}
            )
            let save = try XCTUnwrap(acts.first { $0.id == "file.save" })
            save.action?()
        }
        // the tests run on the phone's simulator: the picture to Photos, the document through the share sheet
        XCTAssertEqual(saved.map(\.lastPathComponent), ["cat.jpg"])
        XCTAssertEqual(shared.map(\.lastPathComponent), ["notes.pdf"])
    }

    func testTheSavePanelIsGivenTheFileUnderTheNameItWasSentWith() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cache-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cached = folder.appending(path: "3f2a9c")
        try Data("meow".utf8).write(to: cached)

        XCTAssertEqual(try AttachmentFolderSaver.copy(cached, named: "3f2a9c"), cached)
        XCTAssertEqual(try AttachmentFolderSaver.copy(cached, named: ""), cached)
        let named = try AttachmentFolderSaver.copy(cached, named: "a/b:c.jpg")
        defer { try? FileManager.default.removeItem(at: named.deletingLastPathComponent()) }
        XCTAssertEqual(named.lastPathComponent, "a-b-c.jpg")
        XCTAssertEqual(try Data(contentsOf: named), Data("meow".utf8))
    }

    func testSaveAllTellsTwoFilesOfOneNameApart() {
        XCTAssertEqual(
            AttachmentFolderSaver.distinct(["photo.jpg", "photo.jpg", "Photo.JPG", "notes", "notes", "", ""]),
            ["photo.jpg", "photo 2.jpg", "Photo 3.JPG", "notes", "notes 2", "", ""]
        )
    }

    func testThePanelOpensInDownloadsUntilAFileWentElsewhere() throws {
        let key = "AttachmentFolderSaver.lastFolder"
        let kept = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(kept, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(AttachmentFolderSaver.startFolder.lastPathComponent, "Downloads")
        let elsewhere = FileManager.default.temporaryDirectory.path
        UserDefaults.standard.set(elsewhere, forKey: key)
        XCTAssertEqual(AttachmentFolderSaver.startFolder.standardizedFileURL.path, URL(filePath: elsewhere).standardizedFileURL.path)
        UserDefaults.standard.set("/no/such/folder", forKey: key)
        XCTAssertEqual(AttachmentFolderSaver.startFolder.lastPathComponent, "Downloads")
    }

    private func attachment(_ name: String, mime: String) -> TackyAttachment {
        TackyAttachment(["url": .string("https://files.example.net/" + name), "mime": .string(mime), "name": .string(name)])
    }
}
