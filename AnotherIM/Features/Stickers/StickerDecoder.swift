import Foundation
import UIKit

/// How a sticker's picture is turned into pixels, for the picker, the pack
/// sheets and a sticker row in a chat. A sticker file is whatever its
/// publisher put there: a small PNG or WebP may declare 20 000 px a side,
/// passes the 512 KiB cap (an own pack has none), and decoded whole is
/// gigabytes. So it goes through `PeerImageDecoder` as every other picture
/// from someone else does: refused past `maximumSourcePixelSize` a side,
/// decoded to at most `maximumPixelSize` a side (a sticker is drawn at
/// 192 pt at most), never at its full size.
enum StickerDecoder {
    /// The longest side decoded: 192 pt at 2x and some.
    static let maximumPixelSize = 512
    /// The longest side a sticker may declare; anything past it is not a
    /// sticker (Telegram's are 512 px, XEP-0449's packs alike).
    static let maximumSourcePixelSize = PeerImageDecoder.SourceLimit.small.side

    /// The picture in the file at `fileURL`, decoded off the caller's actor.
    static func image(at fileURL: URL) async -> UIImage? {
        await PeerImageDecoder.image(at: fileURL, maxPixelSize: maximumPixelSize, limit: .small)
    }

    /// The picture in the file at `fileURL`, decoded here; `nil` when there
    /// is none, it is not a picture, or it declares too many pixels.
    static func imageNow(at fileURL: URL) -> UIImage? {
        PeerImageDecoder.imageNow(at: fileURL, maxPixelSize: maximumPixelSize, limit: .small)
    }

    /// The picture `data` holds, as `imageNow(at:)` reads a file.
    static func image(from data: Data) -> UIImage? {
        PeerImageDecoder.image(from: data, maxPixelSize: maximumPixelSize, limit: .small)
    }

    /// Whether a picture of `width` by `height` px may be decoded.
    static func isSane(width: Int, height: Int) -> Bool {
        PeerImageDecoder.isSane(width: width, height: height, type: nil, limit: .small)
    }
}
