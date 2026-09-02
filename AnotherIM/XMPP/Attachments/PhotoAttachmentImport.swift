import Foundation
import Photos

struct PhotoAttachmentImport {
    let url: URL
    private let directoryURL: URL

    static func load(_ localIdentifier: String) async throws -> PhotoAttachmentImport {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = result.firstObject else {
            throw CocoaError(.fileNoSuchFile)
        }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = preferredResource(from: resources, mediaType: asset.mediaType) else {
            throw CocoaError(.fileReadUnknown)
        }

        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: false
        )
        let url = directoryURL.appendingPathComponent(resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        do {
            try await PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: url,
                options: options
            )
            return PhotoAttachmentImport(url: url, directoryURL: directoryURL)
        } catch {
            try? FileManager.default.removeItem(at: directoryURL)
            throw error
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: directoryURL)
    }

    private static func preferredResource(
        from resources: [PHAssetResource],
        mediaType: PHAssetMediaType
    ) -> PHAssetResource? {
        let preferredTypes: [PHAssetResourceType]
        switch mediaType {
        case .video:
            preferredTypes = [.fullSizeVideo, .video]

        default:
            preferredTypes = [.fullSizePhoto, .photo]
        }
        return preferredTypes.lazy.compactMap { type in
            resources.first(where: { $0.type == type })
        }.first ?? resources.first
    }
}
