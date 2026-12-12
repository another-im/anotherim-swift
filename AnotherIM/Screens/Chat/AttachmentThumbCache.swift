import Synchronization
import UIKit

/// The sender's thumbnails (XEP-0264, a `data:` URI in the row) decoded
/// once, not on every body of the bubble: a row is drawn again and again
/// while the chat scrolls, and the base64 and the image were decoded each
/// time, twice per body. The rows a page or an event brings are decoded
/// off the main actor ahead of their cells (`prewarm`); a cell that comes
/// first decodes its own, once. Keyed as `LinkPreviewImageCache` is: the
/// URL and the URI's length, never the URI itself. NSCache is safe from
/// any thread.
///
/// The sender's picture is the sender's: decoded by `PeerImageDecoder`, so
/// a thumbnail declaring thousands of pixels a side is refused, and none is
/// decoded past the size a bubble draws.
///
/// Also kept: a picture's own proportions once its preview was decoded,
/// so a bubble drawn again (scrolled away and back) has its box at once.
enum AttachmentThumbCache {
    /// The longest side decoded: a bubble's picture at its widest, as the
    /// preview made from the file (`AttachmentMediaInspector`).
    static let maximumPixelSize = AttachmentMediaInspector.previewMaximumPixelSize

    // NSCache locks inside: safe to share across threads.
    nonisolated(unsafe) private static let thumbs: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    /// Thumbnails that did not decode, so they are not tried at every body.
    nonisolated(unsafe) private static let unreadable: NSCache<NSString, NSNull> = {
        let cache = NSCache<NSString, NSNull>()
        cache.countLimit = 256
        return cache
    }()

    nonisolated(unsafe) private static let aspects: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 1024
        return cache
    }()

    /// the keys a prewarm is decoding, so rows a later page or event brings again are not decoded twice at once
    private static let decoding = Mutex<Set<String>>([])

    private static func key(_ attachment: TackyAttachment) -> NSString {
        "\(attachment.thumb.utf8.count)|\(attachment.url)" as NSString
    }

    /// The thumbnail, decoded here only when nothing did it ahead.
    static func thumb(_ attachment: TackyAttachment) -> UIImage? {
        guard !attachment.thumb.isEmpty else { return nil }
        let key = key(attachment)
        if let image = thumbs.object(forKey: key) { return image }
        return decode(attachment, key: key)
    }

    /// The thumbnails of the rows given that are not decoded yet, decoded
    /// off the main actor.
    static func prewarm(_ messages: [TackyMessage]) {
        let missing = messages.lazy.filter { !$0.retracted }.flatMap(\.attachments).filter { attachment in
            guard !attachment.thumb.isEmpty else { return false }
            let key = key(attachment)
            return thumbs.object(forKey: key) == nil && unreadable.object(forKey: key) == nil
        }
        let candidates = Array(missing)
        let attachments = decoding.withLock { keys in candidates.filter { keys.insert(key($0) as String).inserted } }
        guard !attachments.isEmpty else { return }
        Task.detached(priority: .utility) {
            for attachment in attachments {
                let key = key(attachment)
                _ = decode(attachment, key: key)
                _ = decoding.withLock { $0.remove(key as String) }
            }
        }
    }

    @discardableResult
    private static func decode(_ attachment: TackyAttachment, key: NSString) -> UIImage? {
        if unreadable.object(forKey: key) != nil { return nil }
        guard let data = attachment.thumbData,
              let image = PeerImageDecoder.image(from: data, maxPixelSize: maximumPixelSize, limit: .small)
        else {
            unreadable.setObject(NSNull(), forKey: key)
            return nil
        }
        thumbs.setObject(image, forKey: key, cost: PeerImageDecoder.cost(of: image))
        return image
    }

    /// A picture's width over its height, as its decoded preview showed it.
    static func previewAspect(url: String) -> CGFloat? {
        aspects.object(forKey: url as NSString).map { CGFloat($0.doubleValue) }
    }

    static func notePreviewAspect(_ aspect: CGFloat, url: String) {
        guard aspect > 0, aspect.isFinite else { return }
        aspects.setObject(NSNumber(value: Double(aspect)), forKey: url as NSString)
    }
}
