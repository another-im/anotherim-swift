import Photos
import UIKit.UIImage
import another_xmpp_swift

enum AssetExportError: LocalizedError {
    case noImage(info: String)
    case failedImageConversion
    case failedWritingToDisk(underlying: Error)
    case unableToGetData(underlying: Error)
    case codingError
    case noThumbnailData
}

final actor AssetExportService {
    let (errors, errorContinuation) = AsyncStream.makeStream(of: AssetExportError.self, bufferingPolicy: .unbounded)
    let (containers, urlContinuation) = AsyncStream.makeStream(of: FileContainerWrapper.self, bufferingPolicy: .unbounded)
    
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
    
    private let thumbnailSize = CGSize(width: 200, height: 200)
    private let targetSize = CGSize(width: 1920, height: 1920)
    
    // MARK: - Export
    
    func exportAssets(
        _ assets: [PHAsset],
        to directory: URL,
        useEncryption: Bool
    ) async {
        await withTaskGroup(of: Void.self) { group in
            for asset in assets {
                group.addTask {
                    do {
                        switch asset.mediaType {
                        case .image:
                            let container = try await self.createFileContainerForPhoto(asset: asset, storeIn: directory, useEncryption: useEncryption)
                            self.urlContinuation.yield(container)
                            
                        case .video:
                            let container = try await self.createFileContainerForVideo(asset: asset, storeIn: directory, useEncryption: useEncryption)
                            self.urlContinuation.yield(container)
                            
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
    
    // MARK: - Image
    
    private func createFileContainerForPhoto(
        asset: PHAsset,
        storeIn directory: URL,
        useEncryption: Bool
    ) async throws -> FileContainerWrapper {
        let thumbnailData = try await generateImage(for: asset, isThumbnail: true)
        let imageData = try await generateImage(for: asset, isThumbnail: false)
        
        let container = FileContainer(file: imageData, thumbnail: thumbnailData, filetype: "jpeg")
        // TODO: add compressing when we figure out size
        let wrapper = try finalizeContainer(container, storeIn: directory, useEncryption: useEncryption)
        
        return wrapper
    }
    
    private func generateImage(for asset: PHAsset, isThumbnail: Bool) async throws -> Data {
        return try await withCheckedThrowingContinuation { continuation in
            let size = isThumbnail ? thumbnailSize : targetSize
            let contentMode: PHImageContentMode = isThumbnail ? .aspectFill : .aspectFit
            imageManager.requestImage(
                for: asset,
                targetSize: size,
                contentMode: contentMode,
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

                continuation.resume(returning: data)
            }
        }
    }
    
    // MARK: - Video
    
    private func createFileContainerForVideo(
        asset: PHAsset,
        storeIn directory: URL,
        useEncryption: Bool
    ) async throws -> FileContainerWrapper {
        let (videoData, thumbnailData) = try await getVideoAndThumbnailData(asset: asset)
        let container = FileContainer(file: videoData, thumbnail: thumbnailData, filetype: "mov")
        // TODO: add compressing when we figure out size
        let wrapper = try finalizeContainer(container, storeIn: directory, useEncryption: useEncryption)
        
        return wrapper
    }
    
    private func getVideoAndThumbnailData(asset: PHAsset) async throws -> (videoData: Data, thumbnailData: Data) {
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
                
                do {
                    let thumbnailData = try self.generateVideoThumbnail(urlAsset)
                    let data = try Data(contentsOf: urlAsset.url)
                    continuation.resume(returning: (data, thumbnailData))
                } catch {
                    if let exportError = error as? AssetExportError {
                        continuation.resume(throwing: exportError)
                    } else {
                        continuation.resume(throwing: AssetExportError.unableToGetData(underlying: error))
                    }
                }
            }
        }
    }
    
    private func generateVideoThumbnail(_ asset: AVURLAsset) throws -> Data {
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true // use video orientation
        imageGenerator.maximumSize = thumbnailSize
        let time = CMTime(seconds: 0, preferredTimescale: 600) // first frame
        
        do {
            let cgImage = try imageGenerator.copyCGImage(at: time, actualTime: nil)
            let uiImage = UIImage(cgImage: cgImage)
            guard let data = uiImage.jpegData(compressionQuality: 1) else {
                throw AssetExportError.noThumbnailData
            }
            return data
        } catch {
            if let exportError = error as? AssetExportError {
                throw exportError
            } else {
                throw AssetExportError.unableToGetData(underlying: error)
            }
        }
    }
    
    // MARK: - Container
    
    private func finalizeContainer(
        _ container: FileContainer,
        storeIn directory: URL,
        useEncryption: Bool
    ) throws -> FileContainerWrapper {
        var newContainer = container
        var keys: FileContainer.Keys?
        if useEncryption {
            let generatedKeys = try FileContainer.generateKeys()
            keys = generatedKeys
            try newContainer.encrypt(with: generatedKeys)
        }
        
        let filename = newContainer.uuid
        let fileURL = directory.appendingPathComponent(filename)
        guard let data = newContainer.toData() else {
            throw AssetExportError.codingError
        }
        
        do {
            try data.write(to: fileURL)
            return FileContainerWrapper(container: newContainer, keys: keys)
        } catch {
            throw AssetExportError.failedWritingToDisk(underlying: error)
        }
    }
}
