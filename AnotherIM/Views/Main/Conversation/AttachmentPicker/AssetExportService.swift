import Photos
import Combine

enum AssetExportError: LocalizedError {
    case noImage(info: String)
    case failedImageConversion
    case failedWritingToDisk(underlying: Error)
}

final actor AssetExportService {
    let (errors, errorContinuation) = AsyncStream.makeStream(of: AssetExportError.self, bufferingPolicy: .unbounded)
    let (urls, urlContinuation) = AsyncStream.makeStream(of: AttachmentURLType.self, bufferingPolicy: .unbounded)
    
    private lazy var imageManager: PHImageManager = {
        let imageManager = PHImageManager.default()
        
        return imageManager
    }()
    
    private lazy var imageRequestOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        
        return options
    }()
    
    private let targetSize = CGSize(width: 1920, height: 1920)
    
    // MARK: - Export
    
    func exportAssets(_ assets: [PHAsset]) async {
        await withTaskGroup(of: Void.self) { group in
            for asset in assets {
                group.addTask {
                    do {
                        switch asset.mediaType {
                        case .image:
                            let url = try await self.handlePhotoAsset(asset)
                            self.urlContinuation.yield(.photo(url: url))
                            
                        case .video:
                            let url = try await self.handleVideoAsset(asset)
                            self.urlContinuation.yield(.video(url: url))
                            
                        default:
                            print("Unsupported asset type: \(asset.mediaType)")
                        }
                    } catch {
                        print("DEBUG attachments: error while exporting asset \(asset): \(error)")
                        if let exportError = error as? AssetExportError {
                            self.errorContinuation.yield(exportError)
                        }
                    }
                }
            }
        }
    }
    
    private func handlePhotoAsset(_ asset: PHAsset) async throws -> URL {
        return try await withCheckedThrowingContinuation { continuation in
            imageManager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: imageRequestOptions
            ) { image, info in
                guard let image else {
                    var information = ""
                    if let info {
                        information = "\(info)"
                    }
                    continuation.resume(throwing: AssetExportError.noImage(info: information))
                    return
                }
                
                guard let data = image.jpegData(compressionQuality: 1) else {
                    continuation.resume(throwing: AssetExportError.failedImageConversion)
                    return
                }

                // TODO: pass the correct directory
                let tempDir = FileManager.default.temporaryDirectory
                let fileName = UUID().uuidString + ".jpg"
                let fileURL = tempDir.appendingPathComponent(fileName)

                do {
                    try data.write(to: fileURL)
                    continuation.resume(returning: fileURL)
                } catch {
                    continuation.resume(throwing: AssetExportError.failedWritingToDisk(underlying: error))
                }
            }
        }
    }
    
    private func handleVideoAsset(_ asset: PHAsset) async throws -> URL {
        return try await withCheckedThrowingContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat

            imageManager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                guard let urlAsset = avAsset as? AVURLAsset else {
                    var information = ""
                    if let info {
                        information = "\(info)"
                    }
                    continuation.resume(throwing: AssetExportError.noImage(info: information))
                    return
                }

                // TODO: pass the correct directory
                let originalURL = urlAsset.url
                let tempDir = FileManager.default.temporaryDirectory
                let fileName = UUID().uuidString + ".mov"
                let destinationURL = tempDir.appendingPathComponent(fileName)

                do {
                    let data = try Data(contentsOf: originalURL)
                    try data.write(to: destinationURL)
                    continuation.resume(returning: destinationURL)
                } catch {
                    continuation.resume(throwing: AssetExportError.failedWritingToDisk(underlying: error))
                }
            }
        }
    }
}
