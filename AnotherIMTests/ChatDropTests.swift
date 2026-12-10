import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

final class ChatDropTests: XCTestCase {
    private let webArchive = UTType("com.apple.webarchive") ?? .data
    private let docx = UTType("org.openxmlformats.wordprocessingml.document") ?? .data

    func testAPictureGoesAsAPictureWhateverComesBesideIt() {
        XCTAssertEqual(ChatDrop.plan(for: [.heic, .jpeg], onDisk: false), .file(.heic))
        XCTAssertEqual(ChatDrop.plan(for: [.url, .png, .utf8PlainText], onDisk: false), .file(.png), "an image dragged out of a page")
    }

    func testAFileFromDiskGoesAsItsType() {
        XCTAssertEqual(ChatDrop.plan(for: [.pdf, .fileURL], onDisk: true), .file(.pdf))
        XCTAssertEqual(ChatDrop.plan(for: [.plainText], onDisk: true), .file(.plainText), "a .txt from Files")
        XCTAssertEqual(ChatDrop.plan(for: [docx], onDisk: true), .file(docx))
    }

    func testWordsAndLinksAreNotFiles() {
        XCTAssertEqual(ChatDrop.plan(for: [.utf8PlainText, .html, webArchive], onDisk: false), .skip, "a selection dragged out of a page")
        XCTAssertEqual(ChatDrop.plan(for: [.url, .utf8PlainText], onDisk: false), .skip)
        XCTAssertEqual(ChatDrop.plan(for: [], onDisk: false), .skip)
    }

    func testAFolderIsNotSent() {
        XCTAssertEqual(ChatDrop.plan(for: [.folder, .fileURL], onDisk: true), .skip)
        XCTAssertEqual(ChatDrop.plan(for: [.package], onDisk: true), .skip)
    }

    func testDataAloneFromMemoryIsAFile() {
        XCTAssertEqual(ChatDrop.plan(for: [.mpeg4Audio], onDisk: false), .file(.mpeg4Audio))
    }

    func testWordsDraggedOutOfAPageDoNotLightTheChat() {
        for type in [UTType.utf8PlainText, .plainText, .html, .rtf, .url, webArchive] {
            XCTAssertFalse(ChatDrop.offeredTypes.contains { type.conforms(to: $0) }, type.identifier)
        }
        for type in [UTType.jpeg, .heic, .pdf, .zip, .mpeg4Movie, .mp3, .fileURL] {
            XCTAssertTrue(ChatDrop.offeredTypes.contains { type.conforms(to: $0) }, type.identifier)
        }
    }

    func testTheNameIsTheSourcesWithAnExtension() {
        XCTAssertEqual(ChatDrop.name(suggested: "report", original: "abc.pdf", type: .pdf), "report.pdf")
        XCTAssertEqual(ChatDrop.name(suggested: "photo.HEIC", original: "x.heic", type: .heic), "photo.HEIC")
        XCTAssertEqual(ChatDrop.name(suggested: nil, original: "notes.txt", type: .plainText), "notes.txt")
        XCTAssertEqual(ChatDrop.name(suggested: "song", original: "tmp", type: .mp3), "song.mp3")
    }

    /// the system deletes its copy after the handler: the attachment is the app's own copy
    func testADroppedFileIsTheAppsOwnCopy() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString).pdf")
        try Data("%PDF-1.4 words".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let provider = NSItemProvider()
        provider.suggestedName = "report"
        provider.registerFileRepresentation(for: .pdf, openInPlace: true) { completion in
            completion(source, false, nil)
            return nil
        }

        let dropped = await ChatDrop.attachments(from: [provider])

        let attachment = try XCTUnwrap(dropped.attachments.first)
        defer { attachment.fileURL.map { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertEqual(dropped.attachments.count, 1)
        XCTAssertEqual(attachment.name, "report.pdf")
        XCTAssertEqual(attachment.mime, "application/pdf")
        XCTAssertTrue(attachment.temporary)
        XCTAssertNotEqual(attachment.fileURL, source)
        XCTAssertEqual(try attachment.fileURL.map { try Data(contentsOf: $0) }, try Data(contentsOf: source))
        XCTAssertEqual(dropped.unreadable, [])
    }

    func testWordsAreLeftAndTheOrderIsKept() async throws {
        let words = NSItemProvider(object: "hello" as NSString)
        let png = try XCTUnwrap(Self.picture(.png))
        let first = Self.dataProvider(png, type: .png, name: "first")
        let second = Self.dataProvider(png, type: .png, name: "second")

        let dropped = await ChatDrop.attachments(from: [first, words, second])
        defer { dropped.attachments.forEach { $0.fileURL.map { try? FileManager.default.removeItem(at: $0) } } }

        XCTAssertEqual(dropped.attachments.map(\.name), ["first.png", "second.png"])
        XCTAssertEqual(dropped.unreadable, [])
    }

    func testHEICGoesAsJPEGAndTIFFAsPNG() async throws {
        let heic = try XCTUnwrap(Self.picture(.heic))
        let tiff = try XCTUnwrap(Self.picture(.tiff))

        let dropped = await ChatDrop.attachments(from: [
            Self.dataProvider(heic, type: .heic, name: "IMG_0001.HEIC"),
            Self.dataProvider(tiff, type: .tiff, name: "scan")
        ])
        defer { dropped.attachments.forEach { $0.fileURL.map { try? FileManager.default.removeItem(at: $0) } } }

        XCTAssertEqual(dropped.attachments.map(\.name), ["IMG_0001.jpg", "scan.png"])
        XCTAssertEqual(dropped.attachments.map(\.mime), ["image/jpeg", "image/png"])
    }

    func testAnItemThatCannotBeReadIsNamed() async {
        let broken = NSItemProvider()
        broken.suggestedName = "gone.pdf"
        broken.registerFileRepresentation(for: .pdf, openInPlace: false) { completion in
            completion(nil, false, CocoaError(.fileNoSuchFile))
            return nil
        }

        let dropped = await ChatDrop.attachments(from: [broken])

        XCTAssertEqual(dropped.attachments, [])
        XCTAssertEqual(dropped.unreadable, ["gone.pdf"])
    }

    private static func dataProvider(_ data: Data, type: UTType, name: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerDataRepresentation(for: type, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    private static func picture(_ type: UTType) -> Data? {
        let space = CGColorSpaceCreateDeviceRGB()
        let alpha = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha) else {
            return nil
        }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
