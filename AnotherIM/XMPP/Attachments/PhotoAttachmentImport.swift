import Foundation
import Photos
import UniformTypeIdentifiers

/// A Photos asset copied to a temporary file, for an upload.
///
/// The copy is flat (`<tmp>/<uuid>.<ext>`) so whoever sends it can delete
/// the one file; the asset's own file name is kept beside it for the share.
struct PhotoAttachmentImport: Sendable {
    let url: URL
    let originalFilename: String
    let uniformTypeIdentifier: String?

    /// The `type/subtype` the asset's resource says it is, when it does.
    var mediaType: String? {
        uniformTypeIdentifier.flatMap { UTType($0)?.preferredMIMEType }
    }

    static func load(_ localIdentifier: String) async throws -> PhotoAttachmentImport {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = result.firstObject else {
            throw CocoaError(.fileNoSuchFile)
        }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = preferredResource(from: resources, mediaType: asset.mediaType) else {
            throw CocoaError(.fileReadUnknown)
        }

        let fileExtension = (resource.originalFilename as NSString).pathExtension
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: false)
            .appendingPathExtension(fileExtension.isEmpty ? "bin" : fileExtension)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        do {
            try await PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: url,
                options: options
            )
            return PhotoAttachmentImport(
                url: url,
                originalFilename: resource.originalFilename,
                uniformTypeIdentifier: resource.uniformTypeIdentifier
            )
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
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
