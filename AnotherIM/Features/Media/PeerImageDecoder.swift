import Foundation
import ImageIO
import UIKit

/// How a picture someone else made is turned into pixels: an avatar, an
/// inline thumbnail, a link preview's picture, a sticker, a downloaded
/// photo. `UIImage(data:)` decodes at the size the header declares, and a
/// lossless PNG or WebP of a few kilobytes may declare 16 383 px a side --
/// a gigabyte decoded, the app killed, and killed again at every launch
/// while the picture is an avatar on the chat list (audit 2026-11-12, #1).
///
/// So the header is read first and a picture past its `SourceLimit` is
/// refused undecoded; the rest are decoded straight to at most the size the
/// caller draws (`kCGImageSourceThumbnailMaxPixelSize`), orientation
/// applied, never at their full size. The decode is the caller's thread's:
/// `image(at:maxPixelSize:limit:) async` takes it off the caller's actor.
enum PeerImageDecoder {
    /// How many pixels a picture may declare before it is refused.
    struct SourceLimit: Equatable, Sendable {
        /// The longest side.
        let side: Int
        /// Width times height for a JPEG or HEIC, which ImageIO scales as it
        /// decodes, reading a fraction of the pixels.
        let scaledPixels: Int
        /// Width times height for anything else (PNG, WebP, GIF), which is
        /// decoded whole on the way to its thumbnail.
        let wholePixels: Int

        /// Anything drawn small: an avatar, a sender's thumbnail, a link
        /// preview's picture, a sticker. Nobody publishes those past 4096 px.
        static let small = SourceLimit(side: 4096, scaledPixels: 4096 * 4096, wholePixels: 4096 * 4096)
        /// A photo or a picture someone shared as a file: a 48 MP camera
        /// photo and a panorama pass, a lossless one is held to 64 MP
        /// (256 MB decoded on its way down).
        static let picture = SourceLimit(side: 32768, scaledPixels: 256_000_000, wholePixels: 64_000_000)
    }

    /// The picture in the file at `fileURL`, decoded off the caller's actor.
    static func image(at fileURL: URL, maxPixelSize: Int, limit: SourceLimit) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            imageNow(at: fileURL, maxPixelSize: maxPixelSize, limit: limit)
        }.value
    }

    /// The picture in the file at `fileURL`, decoded here; `nil` when there
    /// is none, it is not a picture, or it declares too many pixels.
    static func imageNow(at fileURL: URL, maxPixelSize: Int, limit: SourceLimit) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, options) else { return nil }
        return image(from: source, maxPixelSize: maxPixelSize, limit: limit)
    }

    /// The picture `data` holds, as `imageNow(at:)` reads a file.
    static func image(from data: Data, maxPixelSize: Int, limit: SourceLimit) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return image(from: source, maxPixelSize: maxPixelSize, limit: limit)
    }

    static func image(from source: CGImageSource, maxPixelSize: Int, limit: SourceLimit) -> UIImage? {
        guard maxPixelSize > 0,
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              isSane(width: width, height: height, type: CGImageSourceGetType(source) as String?, limit: limit),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: thumb)
    }

    /// Whether a picture of `width` by `height` px of the ImageIO `type`
    /// may be decoded under `limit`.
    static func isSane(width: Int, height: Int, type: String?, limit: SourceLimit) -> Bool {
        guard width > 0, height > 0, width <= limit.side, height <= limit.side else { return false }
        let scaled = type.map(scaledTypes.contains) ?? false
        return width * height <= (scaled ? limit.scaledPixels : limit.wholePixels)
    }

    /// The types ImageIO decodes at a fraction of their size when asked
    /// for a thumbnail.
    private static let scaledTypes: Set<String> = ["public.jpeg", "public.heic", "public.heif"]

    /// The pixels a decoded picture holds, an NSCache's cost.
    static func cost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 1 }
        return max(1, cgImage.bytesPerRow * cgImage.height)
    }
}
