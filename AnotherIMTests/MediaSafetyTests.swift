import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

/// The audit of 2026-11-12 on pictures: one from someone else is never
/// decoded at the size its header declares (#1), a picture we send says
/// nothing of where it was taken (#4), an avatar nobody draws is withdrawn
/// (#14), and transfers hear their progress after the backend restarts (#18).
final class MediaSafetyTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    // MARK: - Decoding (#1)

    func testAPictureIsDecodedToTheSizeAskedAndNoLarger() throws {
        let image = try XCTUnwrap(PeerImageDecoder.image(from: Self.picture(1000, 600), maxPixelSize: 240, limit: .small))
        XCTAssertEqual(image.cgImage?.width, 240)
        XCTAssertEqual(image.cgImage?.height, 144)
        XCTAssertNil(PeerImageDecoder.image(from: Data("not a picture".utf8), maxPixelSize: 240, limit: .small))
    }

    @MainActor
    func testAWideColourPictureIsPublishedWithEightBitsAChannel() throws {
        // byte 24 of a png is its bit depth: at 16 a 128 px avatar passes the 72 KiB it may have.
        let wide = try Self.widePicture()
        XCTAssertEqual(try ProfileAvatarEncoder.encodePNG(wide, edge: 128).data[24], 8)
        let source = try XCTUnwrap(wide.pngData())
        XCTAssertEqual(source[24], 16)
        XCTAssertEqual(try XCTUnwrap(RoomAvatarEncoding.png(from: source))[24], 8)
    }

    func testATinyPictureDeclaringAHugeSizeIsNeverDecoded() async throws {
        // A few hundred bytes whose header says 16 383 px a side: a gigabyte decoded.
        let bomb = StickerPictureTests.png(Self.picture(64, 64), declaringWidth: 16383, height: 16383)
        XCTAssertLessThan(bomb.count, 4096)
        XCTAssertNil(PeerImageDecoder.image(from: bomb, maxPixelSize: 240, limit: .small))
        XCTAssertNil(PeerImageDecoder.image(from: bomb, maxPixelSize: 640, limit: .picture))

        let url = try Self.write(bomb, extension: "png")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(PeerImageDecoder.imageNow(at: url, maxPixelSize: 320, limit: .picture))
        XCTAssertNil(StickerDecoder.imageNow(at: url))

        // The sender's inline thumbnail, and the preview a download makes.
        let attachment = TackyAttachment([
            "url": .string("https://up.example/\(UUID().uuidString).png"),
            "thumb": .string(AttachmentDataURI.encode(bomb, mediaType: "image/png"))
        ])
        XCTAssertNil(AttachmentThumbCache.thumb(attachment))
        let preview = await AttachmentMediaInspector.preview(forFileAt: url, mediaType: "image/png")
        XCTAssertNil(preview)
    }

    func testTheLimitsTellAScaledTypeFromAWholeOne() {
        let limit = PeerImageDecoder.SourceLimit.picture
        // A 48 MP camera photo and a JPEG panorama pass; a lossless picture that size does not.
        XCTAssertTrue(PeerImageDecoder.isSane(width: 8064, height: 6048, type: "public.heic", limit: limit))
        XCTAssertTrue(PeerImageDecoder.isSane(width: 20000, height: 5000, type: "public.jpeg", limit: limit))
        XCTAssertFalse(PeerImageDecoder.isSane(width: 20000, height: 5000, type: "public.png", limit: limit))
        XCTAssertFalse(PeerImageDecoder.isSane(width: 40000, height: 10, type: "public.jpeg", limit: limit))
        XCTAssertFalse(PeerImageDecoder.isSane(width: 4097, height: 10, type: "public.png", limit: .small))
        XCTAssertFalse(PeerImageDecoder.isSane(width: 0, height: 10, type: nil, limit: .small))
    }

    func testABubblesPreviewIsDecodedOnceAndACancelledOneNotAtAll() async throws {
        let url = try Self.write(Self.picture(1000, 600), extension: "png")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(DecodedPreviewCache.cached(at: url, maxPixelSize: 240, limit: .small))
        let decoded = await DecodedPreviewCache.image(at: url, maxPixelSize: 240, limit: .small)
        let image = try XCTUnwrap(decoded)
        XCTAssertEqual(image.cgImage?.width, 240)
        XCTAssertTrue(DecodedPreviewCache.cached(at: url, maxPixelSize: 240, limit: .small) === image)
        let again = await DecodedPreviewCache.image(at: url, maxPixelSize: 240, limit: .small)
        XCTAssertTrue(again === image, "a bubble drawn again finds it decoded")
        XCTAssertNil(DecodedPreviewCache.cached(at: url, maxPixelSize: 512, limit: .small), "another size is another picture")

        let other = try Self.write(Self.picture(100, 100), extension: "png")
        defer { try? FileManager.default.removeItem(at: other) }
        // cancelled before it ran: the main actor is held until then
        let task = await MainActor.run {
            let task = Task { @MainActor in await DecodedPreviewCache.image(at: other, maxPixelSize: 240, limit: .small) }
            task.cancel()
            return task
        }
        let cancelled = await task.value
        XCTAssertNil(cancelled)
        XCTAssertNil(DecodedPreviewCache.cached(at: other, maxPixelSize: 240, limit: .small))
    }

    func testAPickedPictureIsReadSmall() throws {
        let image = try XCTUnwrap(AvatarService.sourceImage(Self.picture(3000, 2000)))
        XCTAssertEqual(image.cgImage?.width, AvatarService.sourcePixelSize)
    }

    // MARK: - Location (#4)

    func testAPhotoLeavesWithoutItsLocationAndKeepsItsOrientation() throws {
        let source = try Self.write(XCTUnwrap(Self.photo(type: .jpeg)), extension: "jpg")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".part")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: scratch)
        }
        let before = try XCTUnwrap(CGImageSourceCreateWithURL(source as CFURL, nil))
        XCTAssertTrue(ImageLocation.isRecorded(in: before), "the fixture says where")

        let picked = try PickedAttachment.file(source, name: "IMG_0001.jpg", temporary: false)
        let (sent, url) = try AttachmentService.withoutLocation(picked, at: source, scratchURL: scratch)
        XCTAssertEqual(url, scratch)
        XCTAssertEqual(sent.source, PickedAttachment.Source.file(scratch))
        XCTAssertEqual(sent.mime, "image/jpeg")
        XCTAssertEqual(sent.name, "IMG_0001.jpg")
        XCTAssertEqual(sent.size, (try FileManager.default.attributesOfItem(atPath: scratch.path)[.size] as? NSNumber)?.int64Value)

        let after = try XCTUnwrap(CGImageSourceCreateWithURL(scratch as CFURL, nil))
        XCTAssertFalse(ImageLocation.isRecorded(in: after))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(after, 0, nil) as? [CFString: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertNil((properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any])?[kCGImagePropertyIPTCCity])
        XCTAssertEqual((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, 6, "the orientation stays")
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 40)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 30)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifUserComment] as? String, "kept", "the rest of the metadata stays")
    }

    func testEveryTypeThatCanCarryALocationLosesIt() throws {
        for type in [UTType.png, .heic, .tiff] {
            guard let data = Self.photo(type: type) else { continue } // HEIC needs an encoder the simulator may lack
            let source = try Self.write(data, extension: type.preferredFilenameExtension ?? "img")
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".part")
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: scratch)
            }
            guard let before = CGImageSourceCreateWithURL(source as CFURL, nil), ImageLocation.isRecorded(in: before) else {
                continue // a type ImageIO writes no location into
            }
            let written = try XCTUnwrap(ImageLocation.removed(fromFileAt: source, to: scratch), "\(type)")
            XCTAssertEqual(written, type)
            let after = try XCTUnwrap(CGImageSourceCreateWithURL(scratch as CFURL, nil))
            XCTAssertFalse(ImageLocation.isRecorded(in: after), "\(type)")
            let properties = CGImageSourceCopyPropertiesAtIndex(after, 0, nil) as? [CFString: Any]
            XCTAssertEqual((properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue, 6, "\(type)")
        }
    }

    func testAPictureThatSaysNothingOfWhereGoesAsItIs() throws {
        let source = try Self.write(Self.picture(20, 20), extension: "png")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".part")
        defer { try? FileManager.default.removeItem(at: source) }
        let picked = try PickedAttachment.file(source, temporary: false)
        let (sent, url) = try AttachmentService.withoutLocation(picked, at: source, scratchURL: scratch)
        XCTAssertEqual(sent, picked)
        XCTAssertEqual(url, source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))

        // Nor is a file that is not a picture looked into.
        let text = try Self.write(Data("lat 59.33".utf8), extension: "txt")
        defer { try? FileManager.default.removeItem(at: text) }
        let note = try PickedAttachment.file(text, temporary: false)
        XCTAssertEqual(try AttachmentService.withoutLocation(note, at: text, scratchURL: scratch).0, note)
    }

    // MARK: - Avatars (#14)

    @MainActor
    func testAnAvatarNoViewDrawsIsWithdrawnAndOneAScreenKeepsIsNot() async throws {
        let (runtime, transport) = try await makeRuntime()
        let avatars = AvatarService(runtime: runtime, logger: AppLogger())
        avatars.invisibleGrace = .zero
        let bob = try BareJID("bob@example.org")
        let carol = try BareJID("carol@example.org")

        let first = Task { await avatars.watch(bob, account: owner) }
        let second = Task { await avatars.watch(bob, account: owner) }
        await waitUntil { transport.calls("avatar", "visible").count == 1 }
        XCTAssertEqual(transport.last("avatar", "visible")?.args, ["acc": "me@example.org", "jid": "bob@example.org"])

        // One of two views going withdraws nothing; the last one does.
        first.cancel()
        await settle()
        XCTAssertTrue(transport.calls("avatar", "invisible").isEmpty)
        second.cancel()
        await waitUntil { transport.calls("avatar", "invisible").count == 1 }
        XCTAssertEqual(transport.last("avatar", "invisible")?.args, ["acc": "me@example.org", "jid": "bob@example.org"])

        // Drawn again, marked again.
        let again = Task { await avatars.watch(bob, account: owner) }
        await waitUntil { transport.calls("avatar", "visible").count == 2 }
        again.cancel()
        await waitUntil { transport.calls("avatar", "invisible").count == 2 }

        // A pair a screen asked for itself stays marked when a view of it goes.
        await avatars.request(carol, account: owner)
        let drawn = Task { await avatars.watch(carol, account: owner) }
        await settle()
        drawn.cancel()
        await settle()
        XCTAssertEqual(transport.calls("avatar", "invisible").count, 2)
        XCTAssertEqual(transport.calls("avatar", "visible").count, 3)
    }

    @MainActor
    func testAnAvatarDrawnAgainWithinTheGraceIsNeitherWithdrawnNorMarkedAgain() async throws {
        let (runtime, transport) = try await makeRuntime()
        let avatars = AvatarService(runtime: runtime, logger: AppLogger())
        avatars.invisibleGrace = .milliseconds(300)
        let bob = try BareJID("bob@example.org")
        let first = Task { await avatars.watch(bob, account: owner) }
        await waitUntil { transport.calls("avatar", "visible").count == 1 }
        first.cancel()
        await settle()
        let again = Task { await avatars.watch(bob, account: owner) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(transport.calls("avatar", "invisible").isEmpty)
        XCTAssertEqual(transport.calls("avatar", "visible").count, 1)
        again.cancel()
        await waitUntil { transport.calls("avatar", "invisible").count == 1 }
    }

    // MARK: - Transfers (#18)

    func testTransfersHearProgressAgainAfterTheBackendRestarts() async throws {
        let (backend, transport) = try await makeBackend()
        let transfers = TackyTransfers(api: TackyAPI(backend: backend))
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token, frame.module == "http", frame.method == "download" else { return }
            let id = frame.args["id"]
            // Progress, then the reply, as the backend sends them.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                transport.emit("http", "Progress", ["id": id, "loaded": 1, "total": 2])
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                    transport.answer(token, ["status": 200, "size": 2, "path": "/tmp/x"])
                }
            }
        }
        let heard = Heard()
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        try await transfers.download(
            from: try XCTUnwrap(URL(string: "https://up.example/a")), to: destination, maximumByteCount: 0, account: owner, automatic: false
        ) { heard.add($0) }
        XCTAssertEqual(heard.values, [0.5])

        // Retry after `backend Dead`: the backend stops and starts again,
        // every stream of the old one ended.
        await backend.stop()
        try await backend.start()
        await settle()
        try await transfers.download(
            from: try XCTUnwrap(URL(string: "https://up.example/b")), to: destination, maximumByteCount: 0, account: owner, automatic: false
        ) { heard.add($0) }
        XCTAssertEqual(heard.values, [0.5, 0.5], "the second download's progress is heard")
    }

    func testATappedDownloadIsCappedAtItsDeclaredSizeOrAFixedLimit() {
        XCTAssertEqual(
            AttachmentService.requestedByteLimit(declaredSize: 5000),
            5000 + AttachmentService.declaredSizeMargin
        )
        XCTAssertEqual(AttachmentService.requestedByteLimit(declaredSize: 0), AttachmentService.undeclaredSizeLimit)
        XCTAssertEqual(AttachmentService.requestedByteLimit(declaredSize: -1), AttachmentService.undeclaredSizeLimit)
    }

    // MARK: - Fixtures

    /// A red picture of `width` by `height` px, PNG.
    static func picture(_ width: Int, _ height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// A 40 by 30 px photo of `type` taken in Stockholm: GPS in its EXIF,
    /// a city in its IPTC, orientation 6 and a comment; `nil` when ImageIO
    /// cannot write the type here.
    static func photo(type: UTType) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        guard let cgImage = image.cgImage else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 59.3293, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 18.0686, kCGImagePropertyGPSLongitudeRef: "E"
            ],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Stockholm"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "kept"]
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// A 600 px square in display p3, 16 bits a channel, as a phone's camera
    /// or a mac's screenshot gives.
    static func widePicture() throws -> UIImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 600, height: 600, bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: info
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        return UIImage(cgImage: try XCTUnwrap(context.makeImage()))
    }

    static func write(_ data: Data, extension fileExtension: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + fileExtension)
        try data.write(to: url)
        return url
    }
}

/// Progress fractions heard from any thread.
private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [Double] = []

    func add(_ value: Double) {
        lock.lock()
        heard.append(value)
        lock.unlock()
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return heard
    }
}
