import Foundation
import ImageIO
import UIKit

/// How a sticker's picture is turned into pixels, for the picker, the pack
/// sheets and a sticker row in a chat. A sticker file is whatever its
/// publisher put there: a small PNG or WebP may declare 20 000 px a side,
/// passes the 512 KiB cap (an own pack has none), and decoded whole is
/// gigabytes. So the header is read first and a picture past
/// `maximumSourcePixelSize` a side is refused undecoded; the rest are
/// decoded straight to at most `maximumPixelSize` a side (a sticker is
/// drawn at 192 pt at most), never at their full size, as the app's other
/// thumbnails are (ChatCardSupport, AttachmentMediaInspector).
enum StickerDecoder {
    /// The longest side decoded: 192 pt at 2x and some.
    static let maximumPixelSize = 512
    /// The longest side a sticker may declare; anything past it is not a
    /// sticker (Telegram's are 512 px, XEP-0449's packs alike).
    static let maximumSourcePixelSize = 4096

    /// The picture in the file at `fileURL`, decoded off the caller's actor.
    static func image(at fileURL: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            imageNow(at: fileURL)
        }.value
    }

    /// The picture in the file at `fileURL`, decoded here; `nil` when there
    /// is none, it is not a picture, or it declares too many pixels.
    static func imageNow(at fileURL: URL) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, options) else { return nil }
        return image(from: source)
    }

    /// The picture `data` holds, as `imageNow(at:)` reads a file.
    static func image(from data: Data) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return image(from: source)
    }

    private static func image(from source: CGImageSource) -> UIImage? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              isSane(width: width, height: height),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: thumb)
    }

    /// Whether a picture of `width` by `height` px may be decoded.
    static func isSane(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maximumSourcePixelSize && height <= maximumSourcePixelSize
    }
}
