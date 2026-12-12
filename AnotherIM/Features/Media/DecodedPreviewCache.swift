import Foundation
import UIKit

/// a bubble's picture decoded from its file, kept past the bubble, so a cell scrolled away and back
/// does not decode it again
enum DecodedPreviewCache {
    static let costLimit = 48 * 1024 * 1024

    nonisolated(unsafe) private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = costLimit
        return cache
    }()

    private static func key(_ fileURL: URL, maxPixelSize: Int, limit: PeerImageDecoder.SourceLimit) -> NSString {
        "\(maxPixelSize)|\(limit.side)|\(fileURL.path)" as NSString
    }

    static func cached(at fileURL: URL, maxPixelSize: Int, limit: PeerImageDecoder.SourceLimit) -> UIImage? {
        images.object(forKey: key(fileURL, maxPixelSize: maxPixelSize, limit: limit))
    }

    /// a decode not started yet when the caller is cancelled is never started
    static func image(at fileURL: URL, maxPixelSize: Int, limit: PeerImageDecoder.SourceLimit) async -> UIImage? {
        let key = key(fileURL, maxPixelSize: maxPixelSize, limit: limit)
        if let image = images.object(forKey: key) { return image }
        guard !Task.isCancelled else { return nil }
        let decode = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard !Task.isCancelled else { return nil }
            return PeerImageDecoder.imageNow(at: fileURL, maxPixelSize: maxPixelSize, limit: limit)
        }
        let image = await withTaskCancellationHandler { await decode.value } onCancel: { decode.cancel() }
        if let image {
            images.setObject(image, forKey: key, cost: PeerImageDecoder.cost(of: image))
        }
        return image
    }
}
