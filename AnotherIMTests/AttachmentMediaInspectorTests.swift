import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

/// What the app tells about a file's bytes: the media type from a real
/// declared one, the first bytes, ImageIO or the name, in that order; and the
/// previews it makes of a picture or a video -- a bubble's 640 px JPEG, and
/// the 160 px, 64 KiB thumbnail a share goes out with.
final class AttachmentMediaInspectorTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentMediaInspectorTests-\(UUID().uuidString)")

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private func file(_ bytes: [UInt8], name: String = "blob") throws -> URL {
        let url = directory.appendingPathComponent(UUID().uuidString + "-" + name)
        try Data(bytes + [UInt8](repeating: 0, count: 16)).write(to: url)
        return url
    }

    private func sniffed(_ bytes: [UInt8], name: String = "blob") throws -> String {
        AttachmentMediaInspector.mediaType(forFileAt: try file(bytes, name: name), declared: nil, name: name)
    }

    private func ascii(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    // MARK: - Media types

    func testTheFirstBytesNameTheCommonPicturesDocumentsAndSounds() throws {
        XCTAssertEqual(try sniffed([0xFF, 0xD8, 0xFF, 0xE0]), "image/jpeg")
        XCTAssertEqual(try sniffed([0x89, 0x50, 0x4E, 0x47]), "image/png")
        XCTAssertEqual(try sniffed(ascii("GIF89a")), "image/gif")
        XCTAssertEqual(try sniffed(ascii("%PDF-1.7")), "application/pdf")
        XCTAssertEqual(try sniffed(ascii("RIFF") + [0, 0, 0, 0] + ascii("WEBP")), "image/webp")
        XCTAssertEqual(try sniffed(ascii("RIFF") + [0, 0, 0, 0] + ascii("WAVE")), "audio/wav")
        XCTAssertEqual(try sniffed([0x1A, 0x45, 0xDF, 0xA3]), "video/webm")
        XCTAssertEqual(try sniffed(ascii("OggS")), "audio/ogg")
        XCTAssertEqual(try sniffed(ascii("fLaC")), "audio/flac")
        XCTAssertEqual(try sniffed(ascii("ID3")), "audio/mpeg")
        XCTAssertEqual(try sniffed([0xFF, 0xFB, 0x90]), "audio/mpeg", "an MPEG frame's sync bits")
    }

    func testAnISOMediaFileIsNamedByItsBrand() throws {
        func brand(_ name: String) throws -> String {
            try sniffed([0, 0, 0, 0x18] + ascii("ftyp") + ascii(name))
        }
        XCTAssertEqual(try brand("avif"), "image/avif")
        XCTAssertEqual(try brand("heic"), "image/heic")
        XCTAssertEqual(try brand("mif1"), "image/heic")
        XCTAssertEqual(try brand("qt  "), "video/quicktime")
        XCTAssertEqual(try brand("M4A "), "audio/mp4", "the brand in any case")
        XCTAssertEqual(try brand("isom"), "video/mp4")
        XCTAssertEqual(try brand("dash"), "video/mp4")
    }

    func testAZipOrAnUnknownBrandLeavesItToTheName() throws {
        let docx = "report.docx"
        let byName = try XCTUnwrap(AttachmentMediaInspector.mediaType(fromName: docx))
        XCTAssertEqual(try sniffed([0x50, 0x4B, 0x03, 0x04], name: docx), byName, "every Office document is a zip")
        XCTAssertEqual(try sniffed([0, 0, 0, 0x18] + ascii("ftypzzzz"), name: "clip.mov"), "video/quicktime")
        XCTAssertEqual(try sniffed(ascii("plain words"), name: "noextension"), "application/octet-stream")
        XCTAssertNil(AttachmentMediaInspector.mediaType(fromName: "noextension"))
    }

    func testARealDeclaredTypeWinsAndOctetStreamDoesNot() throws {
        let url = try file([0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(AttachmentMediaInspector.mediaType(forFileAt: url, declared: "Text/Plain", name: "a"), "text/plain")
        XCTAssertEqual(AttachmentMediaInspector.mediaType(forFileAt: url, declared: "application/octet-stream", name: "a"), "image/png")
        XCTAssertEqual(
            AttachmentMediaInspector.mediaType(forFileAt: directory.appendingPathComponent("missing.pdf"), declared: nil, name: "missing.pdf"),
            "application/pdf",
            "a file that cannot be read: the name"
        )
    }

    func testAPictureNoMagicNumberNamesIsReadByImageIO() throws {
        let url = directory.appendingPathComponent("picture")
        try XCTUnwrap(Self.picture(width: 8, height: 8, type: .bmp)).write(to: url)
        let type = AttachmentMediaInspector.mediaType(forFileAt: url, declared: nil, name: "picture")
        XCTAssertEqual(type, UTType.bmp.preferredMIMEType)
    }

    // MARK: - Previews

    func testAPicturesPreviewIsAJPEGOfAtMost640OnTheLongSide() async throws {
        let url = directory.appendingPathComponent("wide.png")
        try XCTUnwrap(Self.picture(width: 1000, height: 500, type: .png)).write(to: url)
        let made = await AttachmentMediaInspector.preview(forFileAt: url, mediaType: "image/png")
        let preview = try XCTUnwrap(made)
        let image = try XCTUnwrap(Self.decode(preview))
        XCTAssertEqual(image.type, UTType.jpeg.identifier)
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 320)
    }

    func testTheSharesThumbnailIsAt160AndFitsTheStanza() async throws {
        let url = directory.appendingPathComponent("wide.png")
        try XCTUnwrap(Self.picture(width: 1000, height: 500, type: .png)).write(to: url)
        let made = await AttachmentMediaInspector.wireThumbnail(forFileAt: url, mediaType: "image/png")
        let thumbnail = try XCTUnwrap(made)
        XCTAssertEqual(thumbnail.width, 160)
        XCTAssertEqual(thumbnail.height, 80)
        XCTAssertLessThanOrEqual(thumbnail.jpeg.count, AttachmentMediaInspector.wireThumbnailMaximumByteCount)
        XCTAssertTrue(thumbnail.dataURI.hasPrefix("data:image/jpeg;base64,"))
    }

    func testAVideosPreviewAndThumbnailAreItsFirstFrame() async throws {
        let url = directory.appendingPathComponent("clip.mp4")
        try await Self.writeVideo(to: url, width: 320, height: 240)
        let poster = await AttachmentMediaInspector.preview(forFileAt: url, mediaType: "video/mp4")
        XCTAssertEqual(try XCTUnwrap(Self.decode(try XCTUnwrap(poster))).type, UTType.jpeg.identifier)
        let made = await AttachmentMediaInspector.wireThumbnail(forFileAt: url, mediaType: "video/mp4")
        let thumbnail = try XCTUnwrap(made)
        XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), 160)
        XCTAssertLessThanOrEqual(thumbnail.jpeg.count, AttachmentMediaInspector.wireThumbnailMaximumByteCount)
    }

    func testWhatIsNoPictureOrVideoHasNoPreview() async throws {
        let text = try file(ascii("hello"), name: "a.txt")
        let none = await AttachmentMediaInspector.preview(forFileAt: text, mediaType: "text/plain")
        XCTAssertNil(none)
        let notAVideo = await AttachmentMediaInspector.preview(forFileAt: text, mediaType: "video/mp4")
        XCTAssertNil(notAVideo, "the bytes are not a video")
        let notAPicture = await AttachmentMediaInspector.wireThumbnail(forFileAt: text, mediaType: "image/png")
        XCTAssertNil(notAPicture)
        let noPoster = await AttachmentMediaInspector.wireThumbnail(forFileAt: text, mediaType: "video/mp4")
        XCTAssertNil(noPoster)
        let noThumbnail = await AttachmentMediaInspector.wireThumbnail(forFileAt: text, mediaType: "application/pdf")
        XCTAssertNil(noThumbnail)
    }

    // MARK: - Fixtures

    private static func picture(width: Int, height: Int, type: UTType) -> Data? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func decode(_ data: Data) -> (type: String, width: Int, height: Int)? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = CGImageSourceGetType(source) as String?,
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return (type, image.width, image.height)
    }

    /// A few frames of H.264, one colour.
    private static func writeVideo(to url: URL, width: Int, height: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), String(describing: writer.error))
        writer.startSession(atSourceTime: .zero)
        for frame in 0 ..< 5 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), 0x80, CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, String(describing: writer.error))
    }
}
