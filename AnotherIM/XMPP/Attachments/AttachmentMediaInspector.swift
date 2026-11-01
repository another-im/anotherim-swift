import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small JPEG the app derives from a picture or a video, with its size.
struct AttachmentThumbnail: Equatable, Sendable {
    let jpeg: Data
    let width: Int
    let height: Int

    /// The `data:` URI `message send_file` takes as `thumb`.
    var dataURI: String {
        AttachmentDataURI.encode(jpeg, mediaType: "image/jpeg")
    }
}

/// What the app can tell about a file's bytes: its media type, and the
/// previews it derives from a picture or a video.
enum AttachmentMediaInspector {
    /// The long side of a preview a bubble draws from the downloaded file.
    static let previewMaximumPixelSize = 640
    /// The long side of the XEP-0264 thumbnail we *send*: it is inline in a
    /// stanza that lands in every recipient's store for ever (the JS client
    /// picks the same 160 px), and `file.tcl` refuses more than 64 KiB.
    static let wireThumbnailMaximumPixelSize = 160
    static let wireThumbnailMaximumByteCount = 65536

    // MARK: - Media types

    /// The media type of a file: the declared one when it is a real
    /// `type/subtype`, else what the first bytes say, else the extension.
    static func mediaType(forFileAt url: URL, declared: String?, name: String) -> String {
        if let declared = AttachmentNaming.normalizedMediaType(declared), declared != "application/octet-stream" {
            return declared
        }
        if let detected = filePrefix(url).flatMap(binaryMediaType) {
            return detected
        }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = imageType(source) {
            return type
        }
        return mediaType(fromName: name) ?? "application/octet-stream"
    }

    static func mediaType(for data: Data, declared: String?, name: String) -> String {
        if let declared = AttachmentNaming.normalizedMediaType(declared), declared != "application/octet-stream" {
            return declared
        }
        if let detected = binaryMediaType(data) {
            return detected
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil), let type = imageType(source) {
            return type
        }
        return mediaType(fromName: name) ?? "application/octet-stream"
    }

    static func mediaType(fromName name: String) -> String? {
        let fileExtension = (name as NSString).pathExtension
        guard !fileExtension.isEmpty else { return nil }
        return UTType(filenameExtension: fileExtension)?.preferredMIMEType
    }

    // MARK: - Previews

    /// A JPEG of at most `previewMaximumPixelSize` on the long side for a
    /// picture, or the first frame of a video; `nil` for anything else.
    static func preview(forFileAt url: URL, mediaType: String) async -> Data? {
        if mediaType.hasPrefix("image/") {
            return encodedThumbnail(
                source: CGImageSourceCreateWithURL(url as CFURL, nil),
                maximumPixelSize: previewMaximumPixelSize,
                compressionQuality: 0.82
            )?.jpeg
        }
        if mediaType.hasPrefix("video/") {
            guard let poster = await videoPoster(url: url, maximumPixelSize: previewMaximumPixelSize) else { return nil }
            return jpegData(poster, compressionQuality: 0.82)
        }
        return nil
    }

    /// The thumbnail a share goes out with: at most 160 px and 64 KiB.
    static func wireThumbnail(forFileAt url: URL, mediaType: String) async -> AttachmentThumbnail? {
        if mediaType.hasPrefix("image/") {
            return wireThumbnail(source: CGImageSourceCreateWithURL(url as CFURL, nil))
        }
        if mediaType.hasPrefix("video/") {
            guard let poster = await videoPoster(url: url, maximumPixelSize: wireThumbnailMaximumPixelSize) else { return nil }
            return fitWireThumbnail(poster)
        }
        return nil
    }

    static func wireThumbnail(for data: Data, mediaType: String) -> AttachmentThumbnail? {
        guard mediaType.hasPrefix("image/") else { return nil }
        return wireThumbnail(source: CGImageSourceCreateWithData(data as CFData, nil))
    }

    /// The pixel size of a picture, orientation applied.
    static func imageDimensions(forFileAt url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let dimensions = imageDimensions(source)
        guard dimensions.0 > 0, dimensions.1 > 0 else { return nil }
        return dimensions
    }
}

private extension AttachmentMediaInspector {
    static func filePrefix(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 16)
    }

    static func binaryMediaType(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) {
            return "image/jpeg"
        }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return "image/png"
        }
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) {
            return "image/gif"
        }
        if bytes.starts(with: [0x25, 0x50, 0x44, 0x46, 0x2D]) {
            return "application/pdf"
        }
        if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            // A zip: every Office document is one; the
            // name decides, this only rules out a picture.
            return nil
        }
        if bytes.starts(with: [0x52, 0x49, 0x46, 0x46]), bytes.count >= 12 {
            let form = String(bytes: bytes[8 ..< 12], encoding: .ascii)
            if form == "WEBP" { return "image/webp" }
            if form == "WAVE" { return "audio/wav" }
        }
        if bytes.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) {
            return "video/webm"
        }
        if bytes.starts(with: [0x4F, 0x67, 0x67, 0x53]) {
            return "audio/ogg"
        }
        if bytes.starts(with: [0x66, 0x4C, 0x61, 0x43]) {
            return "audio/flac"
        }
        if bytes.starts(with: [0x49, 0x44, 0x33])
            || (bytes.count >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0)
        {
            return "audio/mpeg"
        }
        guard bytes.count >= 12, String(bytes: bytes[4 ..< 8], encoding: .ascii) == "ftyp" else {
            return nil
        }
        let brand = String(bytes: bytes[8 ..< 12], encoding: .ascii)?.lowercased()
        switch brand {
        case "avif", "avis":
            return "image/avif"

        case "heic", "heix", "hevc", "hevx", "mif1", "msf1":
            return "image/heic"

        case "qt  ":
            return "video/quicktime"

        case "m4a ":
            return "audio/mp4"

        case "isom", "iso2", "mp41", "mp42", "avc1", "m4v ", "dash":
            return "video/mp4"

        default:
            return nil
        }
    }

    static func imageType(_ source: CGImageSource) -> String? {
        guard
            let identifier = CGImageSourceGetType(source) as String?,
            let type = UTType(identifier)
        else {
            return nil
        }
        return type.preferredMIMEType
    }

    static func imageDimensions(_ source: CGImageSource) -> (Int, Int) {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = properties[kCGImagePropertyPixelHeight] as? NSNumber
        else {
            return (0, 0)
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if (5 ... 8).contains(orientation) {
            return (height.intValue, width.intValue)
        }
        return (width.intValue, height.intValue)
    }

    static func wireThumbnail(source: CGImageSource?) -> AttachmentThumbnail? {
        guard let source else { return nil }
        for pixelSize in [wireThumbnailMaximumPixelSize, 128, 96, 64] {
            for quality in [0.65, 0.5, 0.35, 0.25] {
                guard let thumbnail = encodedThumbnail(
                    source: source,
                    maximumPixelSize: pixelSize,
                    compressionQuality: quality
                ) else {
                    continue
                }
                if thumbnail.jpeg.count <= wireThumbnailMaximumByteCount {
                    return thumbnail
                }
            }
        }
        return nil
    }

    static func fitWireThumbnail(_ image: CGImage) -> AttachmentThumbnail? {
        for quality in [0.65, 0.5, 0.35, 0.25] {
            guard let jpeg = jpegData(image, compressionQuality: quality) else { continue }
            if jpeg.count <= wireThumbnailMaximumByteCount {
                return AttachmentThumbnail(jpeg: jpeg, width: image.width, height: image.height)
            }
        }
        return nil
    }

    static func encodedThumbnail(
        source: CGImageSource?,
        maximumPixelSize: Int,
        compressionQuality: CGFloat
    ) -> AttachmentThumbnail? {
        guard let source else { return nil }
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
            ] as CFDictionary
        ) else {
            return nil
        }
        guard let jpeg = jpegData(image, compressionQuality: compressionQuality) else { return nil }
        return AttachmentThumbnail(jpeg: jpeg, width: image.width, height: image.height)
    }

    /// The first frame of a video, scaled to fit `maximumPixelSize`.
    static func videoPoster(url: URL, maximumPixelSize: Int) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumPixelSize, height: maximumPixelSize)
        do {
            let result = try await generator.image(at: .zero)
            return result.image
        } catch {
            return nil
        }
    }

    /// A JPEG of `image`, through ImageIO so both platforms share it.
    static func jpegData(_ image: CGImage, compressionQuality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: compressionQuality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
