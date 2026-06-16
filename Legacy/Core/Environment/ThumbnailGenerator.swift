import UIKit.UIImage
import AVFoundation

enum ThumbnailError: Error {
    case decodingFailed
    case dataConversionFailed
    case generationFailed
}

final actor ThumbnailGenerator {
    private let thumbnailWidth: CGFloat = 200
    
    func generateImageThumbnail(from data: Data) async throws -> Data {
        guard let image = UIImage(data: data) else {
            throw ThumbnailError.decodingFailed
        }
        let targetSize = CGSize(width: thumbnailWidth, height: thumbnailWidth)
        let thumbnail = image.preparingThumbnail(of: targetSize) ?? image
        guard let jpegData = thumbnail.jpegData(compressionQuality: 1) else {
            throw ThumbnailError.dataConversionFailed
        }
        return jpegData
    }
    
    func generateVideoThumbnail(from data: Data) async throws -> Data {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try data.write(to: tempURL)
        
        let asset = AVURLAsset(url: tempURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailWidth, height: thumbnailWidth)
        
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        let cgImage: CGImage = try await withCheckedThrowingContinuation { continuation in
            generator.generateCGImageAsynchronously(for: time) { image, _, error in
                if let error {
                    //continuation.resume(throwing: AssetExportError.unableToGetData(underlying: error))
                    return
                }

                guard let image else {
                    //continuation.resume(throwing: AssetExportError.noThumbnailData)
                    return
                }

                continuation.resume(returning: image)
            }
        }
        
        let image = UIImage(cgImage: cgImage)
        guard let jpegData = image.jpegData(compressionQuality: 1) else {
            throw ThumbnailError.dataConversionFailed
        }
        return jpegData
    }
}
