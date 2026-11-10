import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

/// An iPhone photo goes out as a JPEG, not the camera's HEIC.
final class PhotoAttachmentImportTests: XCTestCase {
    private func heicFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).heic")
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let image = try XCTUnwrap(context.makeImage())
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw XCTSkip("no HEIC encoder here")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw XCTSkip("no HEIC encoder here") }
        return url
    }

    func testAHEICPhotoBecomesAJPEGOfTheSameSize() throws {
        let heic = try heicFile()
        let imported = PhotoAttachmentImport(url: heic, originalFilename: "IMG_0001.HEIC", uniformTypeIdentifier: UTType.heic.identifier)
        let converted = try imported.readableEverywhere()
        defer { converted.remove() }

        XCTAssertEqual(converted.originalFilename, "IMG_0001.jpg")
        XCTAssertEqual(converted.mediaType, "image/jpeg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: heic.path), "the HEIC copy is not left behind")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(converted.url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 64)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 48)
    }

    func testAJPEGOrAVideoIsLeftAsItIs() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try Data([0, 1, 2]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let video = PhotoAttachmentImport(url: url, originalFilename: "IMG_0002.MOV", uniformTypeIdentifier: UTType.quickTimeMovie.identifier)
        let same = try video.readableEverywhere()
        XCTAssertEqual(same.url, url)
        XCTAssertEqual(same.originalFilename, "IMG_0002.MOV")
    }
}
