import Foundation
import UIKit
import XCTest
@testable import AnotherIM

/// The review of 2026-11-10 on stickers: a stranger's picture capped when
/// tapped as when fetched by itself, a failure not asked again, a fetch
/// nobody waits for cancelled, a picture declaring too many pixels never
/// decoded, a twice-listed sticker drawn once, a read that waits for the
/// read under way, and a library that starts once the runtime is up.
final class StickerPictureTests: XCTestCase {
    private static let packJSON = StickerTests.packJSON

    // MARK: - Pictures

    func testATappedForeignPictureIsCappedAndOnlyTheAutomaticOneIsJudged() {
        let cap = StickerRules.foreignPictureMaxBytes
        XCTAssertEqual(
            StickerRules.pictureAsk(from: "bob@example.org", automatic: true),
            .init(maximumByteCount: cap, automatic: true, sender: "bob@example.org")
        )
        // A tap is the reader's ask, of a stranger's file all the same.
        XCTAssertEqual(
            StickerRules.pictureAsk(from: "bob@example.org", automatic: false),
            .init(maximumByteCount: cap, automatic: false, sender: nil)
        )
        XCTAssertEqual(StickerRules.pictureAsk(from: "", automatic: true), .init(maximumByteCount: 0, automatic: false, sender: nil))
        XCTAssertEqual(StickerRules.pictureAsk(from: "", automatic: false), .init(maximumByteCount: 0, automatic: false, sender: nil))
    }

    func testPictureDownloadsCarryTheCapAndAFailureIsNotAskedAgainByItself() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.module == "http", frame.method == "download" {
                transport?.fail(token, "refused")
            } else {
                transport?.answer(token, "")
            }
        }
        let pictures = StickerPictures(account: "ann@example.org") { runtime }
        let foreign = "https://evil.example/\(UUID().uuidString).png"

        let automatic = await pictures.image(url: foreign, from: "bob@example.org")
        XCTAssertNil(automatic)
        let auto = try XCTUnwrap(transport.last("http", "download")?.args)
        XCTAssertEqual(auto["max_bytes"], 524_288)
        XCTAssertEqual(auto["auto"], 1)
        XCTAssertEqual(auto["sticker"], 1)
        XCTAssertEqual(auto["from"], "bob@example.org")

        let tapped = await pictures.image(url: foreign, from: "bob@example.org", automatic: false)
        XCTAssertNil(tapped)
        let tap = try XCTUnwrap(transport.last("http", "download")?.args)
        XCTAssertEqual(tap["max_bytes"], 524_288, "a tap on a stranger's picture is capped too")
        XCTAssertEqual(tap["auto"], .null)
        XCTAssertEqual(tap["from"], .null)

        let own = "https://up.example/\(UUID().uuidString).png"
        let ownImage = await pictures.image(url: own)
        XCTAssertNil(ownImage)
        XCTAssertEqual(transport.last("http", "download")?.args["max_bytes"], .null)
        let asked = transport.calls("http", "download").count
        // A failed own picture waits for a tap or a fresh sheet, as a stranger's does.
        let again = await pictures.image(url: own)
        XCTAssertNil(again)
        XCTAssertEqual(transport.calls("http", "download").count, asked)
        await pictures.forgetFailures()
        _ = await pictures.image(url: own)
        XCTAssertEqual(transport.calls("http", "download").count, asked + 1)
    }

    func testAPictureNobodyWaitsForIsCancelled() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token, frame.module != "http" else { return }
            transport?.answer(token, "")
        }
        let pictures = StickerPictures(account: "ann@example.org") { runtime }
        let url = "https://up.example/\(UUID().uuidString).png"
        let first = Task { await pictures.image(url: url) }
        let second = Task { await pictures.image(url: url) }
        await waitUntil { transport.last("http", "download") != nil }
        await settle()
        XCTAssertEqual(transport.calls("http", "download").count, 1, "one fetch for both asks")

        first.cancel()
        await settle()
        XCTAssertNil(transport.last("http", "cancel"), "another ask still waits")
        second.cancel()
        await waitUntil { transport.last("http", "cancel") != nil }
        let id = transport.last("http", "download")?.args["id"]
        XCTAssertEqual(transport.last("http", "cancel")?.args["id"], id)
        _ = await (first.value, second.value)
    }

    // MARK: - Decoding

    func testTheDecoderDownsamplesAndRefusesAHugeDeclaredSize() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 600), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1000, height: 600))
        }
        let image = try XCTUnwrap(StickerDecoder.image(from: big))
        XCTAssertEqual(max(image.size.width, image.size.height) * image.scale, CGFloat(StickerDecoder.maximumPixelSize))

        // A tiny PNG whose header declares 20 000 px a side is never decoded.
        let bomb = Self.png(big, declaringWidth: 20_000, height: 20_000)
        XCTAssertLessThan(bomb.count, 64 * 1024)
        XCTAssertNil(StickerDecoder.image(from: bomb))
        XCTAssertNil(StickerDecoder.image(from: Data("not a picture".utf8)))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try bomb.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(StickerDecoder.imageNow(at: url))

        XCTAssertTrue(StickerDecoder.isSane(width: 512, height: 512))
        XCTAssertFalse(StickerDecoder.isSane(width: 512, height: StickerDecoder.maximumSourcePixelSize + 1))
        XCTAssertFalse(StickerDecoder.isSane(width: 0, height: 10))
    }

    func testTheDecodedPicturesAreHeldByTheirPixelsNotOnlyByTheirCount() {
        // 400 pictures of 512 px are 400 MB: the pixels are capped, not only the count
        XCTAssertEqual(StickerPictures.memory.countLimit, 400)
        XCTAssertEqual(StickerPictures.memory.totalCostLimit, 48 * 1024 * 1024)
    }

    /// `png` with its IHDR's size rewritten (and its CRC made good again).
    static func png(_ png: Data, declaringWidth width: UInt32, height: UInt32) -> Data {
        var bytes = [UInt8](png)
        // 8 signature bytes, then IHDR: length (4), "IHDR" (4), width, height.
        for (offset, value) in [(16, width), (20, height)] {
            for index in 0 ..< 4 {
                bytes[offset + index] = UInt8((value >> (24 - 8 * UInt32(index))) & 0xFF)
            }
        }
        let crc = crc32(bytes[12 ..< 29])
        for index in 0 ..< 4 {
            bytes[29 + index] = UInt8((crc >> (24 - 8 * UInt32(index))) & 0xFF)
        }
        return Data(bytes)
    }

    private static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }

    // MARK: - Twice-listed stickers

    func testAPackListingOneStickerTwiceIsDrawnOnce() {
        var pack = StickerTests.pack
        pack.stickers += [pack.stickers[0]]
        XCTAssertEqual(StickerRules.distinct(pack).stickers.map(\.id), ["s1", "s2"])
        var other = StickerTests.pack
        other.name = "Again"
        XCTAssertEqual(StickerRules.distinct([pack, other]).map(\.name), ["Cats"])
        XCTAssertEqual(StickerRules.recents(["s1", "s1"], in: [pack]).map(\.id), ["P1/s1"])
        XCTAssertEqual(StickerRules.ownURLs([pack]), ["https://up.example/1.webp", "https://up.example/2.png"])
    }

    // MARK: - The library

    @MainActor
    func testAReadAsksWhileOneIsOutWaitsForTheReadAfterIt() async throws {
        let (runtime, transport) = try await makeRuntime()
        let tokens = TokenBox()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.method == "packs" { tokens.append(token) } else { transport?.answer(token, "") }
        }
        let library = StickerLibrary(account: "ann@example.org") { runtime }
        let first = Task { await library.read() }
        await waitUntil { tokens.count == 1 }
        let secondDone = Flag()
        let second = Task {
            await library.read()
            secondDone.value = true
        }
        await settle()
        let renamed: JSONValue = ["id": "P2", "name": "Cats", "stickers": [["id": "s1", "hash": "sha-256:s1", "mime": "image/webp"]]]
        transport.answer(tokens[0], [Self.packJSON])
        await waitUntil { tokens.count == 2 }
        await settle()
        XCTAssertFalse(secondDone.value, "the second read waits for the read after the one it found")
        XCTAssertEqual(library.packs?.map(\.id), ["P1"])
        transport.answer(tokens[1], [renamed])
        await second.value
        XCTAssertEqual(library.packs?.map(\.id), ["P2"])
        await first.value
        XCTAssertEqual(transport.calls("stickers", "packs").count, 2)
    }

    @MainActor
    func testALibraryStartedWithoutARuntimeStartsOnceThereIsOne() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { _ in [Self.packJSON] }
        let box = RuntimeBox()
        let library = StickerLibrary(account: "ann@example.org") { box.runtime }
        library.start()
        await settle()
        XCTAssertNil(library.packs)
        box.runtime = runtime
        library.start()
        await waitUntil { await MainActor.run { library.packs != nil } }
        let reads = transport.calls("stickers", "packs").count
        transport.emit("stickers", "PacksChanged", ["acc": "ann@example.org"])
        await waitUntil { transport.calls("stickers", "packs").count == reads + 1 }
    }
}

/// The tokens of frames held unanswered, from any thread.
private final class TokenBox: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [JSONValue] = []

    var count: Int { lock.withLock { tokens.count } }

    subscript(index: Int) -> JSONValue { lock.withLock { tokens[index] } }

    func append(_ token: JSONValue) {
        lock.withLock { tokens.append(token) }
    }
}

@MainActor
private final class RuntimeBox {
    var runtime: XMPPRuntime?
}

@MainActor
private final class Flag {
    var value = false
}
