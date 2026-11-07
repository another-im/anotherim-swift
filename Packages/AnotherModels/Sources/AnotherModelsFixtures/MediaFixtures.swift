import AnotherModels
import Foundation

public extension Fixtures {
    /// Three months of a chat's media with Alice, newest last: pictures most
    /// days, now and then a video, a file, a voice note or a link.
    static let gallery: [MessageItem] = Array((0 ..< 90).compactMap { day in
        let date = ago(Double(day) * 60 * 24 + 37)
        let sender = day % 3 == 0 ? me : alice
        var item = MessageItem(key: key(date), sender: sender, body: "")
        switch day % 9 {
        case 0, 2, 4, 6:
            item.attachments = [Attachment(kind: .image, name: "IMG_\(4000 + day).jpg", mime: "image/jpeg", size: 1_200_000, aspect: 4.0 / 3)]
            if day % 4 == 0 { item.body = "Day \(90 - day) on the ridge" }
        case 1:
            item.attachments = [Attachment(kind: .video, name: "clip.mp4", mime: "video/mp4", size: 8_400_000, aspect: 16.0 / 9, duration: Double(20 + day))]
        case 3:
            item.attachments = [Attachment(kind: .file, name: "Route \(day).gpx", mime: "application/gpx+xml", size: 48_000)]
        case 5:
            item.attachments = [Attachment(kind: .voice, mime: "audio/ogg", size: 32_000, duration: Double(5 + day % 30))]
        case 7:
            item.body = "Look: https://example.org/trails/\(day) and the forecast"
        default:
            return nil
        }
        return item
    }.reversed())
}

extension MediaClient {
    /// `Fixtures.gallery` for any chat, 24 to a page. Pictures are on this
    /// device at once (small generated bitmaps); videos and the rest wait.
    @MainActor
    public static func fixture(rows: [MessageItem] = Fixtures.gallery) -> MediaClient {
        func carries(_ message: MessageItem, _ kind: MediaKind) -> Bool {
            switch kind {
            case .media: message.attachments.contains { [.image, .video, .gif, .sticker, .videoNote].contains($0.kind) }
            case .files: message.attachments.contains { $0.kind == .file }
            case .voice: message.attachments.contains { $0.kind == .voice || $0.kind == .audio }
            case .links: message.body.contains("://")
            }
        }
        return MediaClient(
            page: { _, kind, before in
                Array(rows.reversed().filter { carries($0, kind) && $0.key < (before ?? .max) }.prefix(24))
            },
            counts: { _ in
                Dictionary(uniqueKeysWithValues: MediaKind.allCases.map { kind in (kind, rows.filter { carries($0, kind) }.count) })
            },
            media: { _, message, index in
                guard message.attachments.indices.contains(index), message.attachments[index].kind == .image else { return .remote }
                return Bitmap.file(seed: Int(message.key / 1_000_000 % 997)).map { .loaded(file: $0, preview: nil) } ?? .remote
            },
            mediaChanges: { _, _, _ in AsyncStream { $0.finish() } },
            fetchMedia: { _, _, _ in }
        )
    }
}

/// A small gradient as a BMP file, which every platform's image decoder reads.
enum Bitmap {
    static func file(seed: Int) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(seed).bmp")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let (width, height) = (240, 180)
        let row = (width * 3 + 3) / 4 * 4
        var data = Data()
        func le(_ value: Int, _ bytes: Int) { for shift in 0 ..< bytes { data.append(UInt8((value >> (8 * shift)) & 0xFF)) } }
        data.append(contentsOf: [0x42, 0x4D])
        le(54 + row * height, 4); le(0, 4); le(54, 4)
        le(40, 4); le(width, 4); le(height, 4); le(1, 2); le(24, 2); le(0, 4); le(row * height, 4); le(2835, 4); le(2835, 4); le(0, 4); le(0, 4)
        let hue = Double(seed % 12) / 12
        for y in 0 ..< height {
            for x in 0 ..< width {
                let t = Double(x + y) / Double(width + height)
                data.append(UInt8(255 * (0.4 + 0.5 * t)))
                data.append(UInt8(255 * (0.3 + 0.6 * abs(hue - t))))
                data.append(UInt8(255 * (0.2 + 0.7 * hue)))
            }
            data.append(contentsOf: [UInt8](repeating: 0, count: row - width * 3))
        }
        return (try? data.write(to: url)) == nil ? nil : url
    }
}
