import UIKit.UIImage
import AVFoundation

enum MediaCompressionError: LocalizedError {
    case unsupportedType
    case unableToInitImage
    case initialFileTooLarge
    case compressionFailed
    case compressionHanging
    case unableToGetFileSize
    case unknown(underlyingError: Error?)
}

final actor MediaCompressorService {
//    func compress(
//        attachment: AttachmentURLType,
//        targetSizeBytes: Int
//    ) async throws -> URL {
//        switch attachment {
//        case .photo(let url):
//            return try await compressImage(at: url, targetSizeBytes: targetSizeBytes)
//            
//        case .video(let url):
//            return try await compressVideo(at: url, targetSizeBytes: targetSizeBytes)
//            
//        case .file:
//            throw MediaCompressionError.unsupportedType
//        }
//    }
    
    // MARK: - Compressing images

    private func compressImage(at url: URL, targetSizeBytes: Int) async throws -> URL {
        // swiftlint:disable indentation_width
        guard let imageData = try? Data(contentsOf: url),
              let image = UIImage(data: imageData) else {
            throw MediaCompressionError.unableToInitImage
        }
        // swiftlint:enable indentation_width
        
            let compressedData = compressLikeMonal(image, targetSizeBytes: targetSizeBytes)
        //   let compressedData = compressWithBinarySearch(image, targetSizeBytes: targetSizeBytes)

        guard let finalData = compressedData, finalData.count <= targetSizeBytes else {
            throw MediaCompressionError.initialFileTooLarge
        }

        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        try finalData.write(to: outputURL)
        return outputURL
    }

    private func compressLikeMonal(_ image: UIImage, targetSizeBytes: Int) -> Data? {
        let qualityList: [CGFloat] = [0.96, 0.80, 0.64, 0.48, 0.32, 0.24, 0.16, 0.10, 0.09, 0.08, 0.07, 0.06, 0.05, 0.04, 0.03, 0.02, 0.01]

        for quality in qualityList {
            if let data = image.jpegData(compressionQuality: quality), data.count <= targetSizeBytes {
                return data
            }
        }
        return nil
    }

    private func compressWithBinarySearch(_ image: UIImage, targetSizeBytes: Int) -> Data? {
        var minQuality: CGFloat = 0.01
        var maxQuality: CGFloat = 1.0
        var bestData: Data?
        let tolerance = 0.01

        while (maxQuality - minQuality) > tolerance {
            let midQuality = (minQuality + maxQuality) / 2
            guard let data = image.jpegData(compressionQuality: midQuality) else { break }

            if data.count > targetSizeBytes {
                maxQuality = midQuality
            } else {
                bestData = data
                minQuality = midQuality
            }
        }

        return bestData
    }

    // MARK: - Compressing video
    
    private func compressVideo(at url: URL, targetSizeBytes: Int) async throws -> URL {
        let asset = AVAsset(url: url)
        // AVAssetExportPresetHEVC1920x1080
        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else {
            throw MediaCompressionError.compressionFailed
        }

        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mp4
        exportSession.shouldOptimizeForNetworkUse = true
        
        if #available(iOS 18, *) {
            try await exportSession.export(to: outputURL, as: .mp4, isolation: self)
        } else {
            try await withCheckedThrowingContinuation { continuation in
                exportSession.exportAsynchronously {
                    switch exportSession.status {
                    case .completed:
                        continuation.resume(returning: ())
                        
                    case .failed, .cancelled:
                        continuation.resume(throwing: MediaCompressionError.compressionFailed)
                        
                    case .waiting, .exporting, .unknown:
                        // exportSession should not end in these states
                        // but if it somehow does, treat it as a failure to avoid hanging
                        continuation.resume(throwing: MediaCompressionError.compressionHanging)
                        
                    @unknown default:
                        continuation.resume(throwing: MediaCompressionError.unknown(underlyingError: nil))
                    }
                }
            }
        }
        do {
            guard let finalSize = try outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw MediaCompressionError.unableToGetFileSize
            }
            
            if finalSize > targetSizeBytes {
                throw MediaCompressionError.initialFileTooLarge
            }

            return outputURL
        } catch {
            throw MediaCompressionError.unknown(underlyingError: error)
        }
    }
}
