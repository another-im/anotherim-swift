import Foundation
import ImageIO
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
            let copied = PhotoAttachmentImport(
                url: url,
                originalFilename: resource.originalFilename,
                uniformTypeIdentifier: resource.uniformTypeIdentifier
            )
            return try await Task.detached(priority: .userInitiated) { try copied.readableEverywhere() }.value
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    /// The JPEG quality a converted photo is written at.
    static let jpegQuality = 0.9

    /// A HEIC or HEIF photo (what an iPhone's camera takes) as a JPEG: the
    /// other clients -- browsers, Conversations, Dino, the desktop ones --
    /// mostly cannot open HEIC, and the user's photos came through as files
    /// "noone can open" (2026-11-10). The picture's own metadata goes with
    /// it as it came (its orientation among it), all but where it was taken,
    /// which the upload takes out of every picture (`ImageLocation`); any
    /// other file is returned as it is.
    func readableEverywhere() throws -> PhotoAttachmentImport {
        guard let type = uniformTypeIdentifier.flatMap(UTType.init), type.conforms(to: .heic) || type.conforms(to: .heif) else {
            return self
        }
        let jpegURL = url.deletingPathExtension().appendingPathExtension("jpg")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let destination = CGImageDestinationCreateWithURL(jpegURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let properties = [kCGImageDestinationLossyCompressionQuality: Self.jpegQuality] as CFDictionary
        CGImageDestinationAddImageFromSource(destination, source, 0, properties)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: jpegURL)
            throw CocoaError(.fileWriteUnknown)
        }
        remove()
        let name = (originalFilename as NSString).deletingPathExtension
        return PhotoAttachmentImport(
            url: jpegURL,
            originalFilename: (name.isEmpty ? "photo" : name) + ".jpg",
            uniformTypeIdentifier: UTType.jpeg.identifier
        )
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
