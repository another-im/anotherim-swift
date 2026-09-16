import AnotherXMPPC
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct AttachmentMediaInspection: Sendable {
    let mediaType: String
    let width: UInt32
    let height: UInt32
    let thumbnailData: Data?
    let displayPreviewData: Data?
}

enum AttachmentMediaInspector {
    // ponytail: 1600 px covers the current iPhone-only UI; revisit if iPad is added.
    private static let displayPreviewMaximumPixelSize = 1600

    static func inspect(data: Data, declared: String?) -> AttachmentMediaInspection {
        inspect(
            source: CGImageSourceCreateWithData(data as CFData, nil),
            declared: declared,
            detected: binaryMediaType(data)
        )
    }

    static func inspect(url: URL, declared: String?) -> AttachmentMediaInspection {
        inspect(
            source: CGImageSourceCreateWithURL(url as CFURL, nil),
            declared: declared,
            detected: filePrefix(url).flatMap(binaryMediaType)
        )
    }

    static func mediaType(for data: Data, declared: String?) -> String {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        return source.flatMap(imageType)
            ?? binaryMediaType(data)
            ?? AttachmentMetadata.normalizedMediaType(declared)
            ?? "application/octet-stream"
    }

    static func name(for attachment: AttachmentSnapshot, mediaType: String) -> String {
        let current = AttachmentMetadata.name(for: attachment, mediaType: mediaType)
        guard let fileExtension = UTType(mimeType: mediaType)?.preferredFilenameExtension else {
            return current
        }
        let path = current as NSString
        let currentExtension = path.pathExtension.lowercased()
        guard !currentExtension.isEmpty else {
            return current + "." + fileExtension
        }
        let currentType = UTType(filenameExtension: currentExtension)?.preferredMIMEType
        guard currentExtension == "bin" || currentType == nil || currentType != mediaType else {
            return current
        }
        return path.deletingPathExtension + "." + fileExtension
    }

    static func thumbnailData(for data: Data) -> Data? {
        previewData(source: CGImageSourceCreateWithData(data as CFData, nil))
    }

    static func thumbnailData(for url: URL) -> Data? {
        previewData(source: CGImageSourceCreateWithURL(url as CFURL, nil))
    }
}

private extension AttachmentMediaInspector {
    static func inspect(
        source: CGImageSource?,
        declared: String?,
        detected: String?
    ) -> AttachmentMediaInspection {
        let mediaType = source.flatMap(imageType)
            ?? detected
            ?? AttachmentMetadata.normalizedMediaType(declared)
            ?? "application/octet-stream"
        let dimensions = source.map(imageDimensions) ?? (0, 0)
        return AttachmentMediaInspection(
            mediaType: mediaType,
            width: dimensions.0,
            height: dimensions.1,
            thumbnailData: previewData(source: source),
            displayPreviewData: displayPreviewData(source: source)
        )
    }

    static func filePrefix(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 16)
    }

    static func binaryMediaType(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.starts(with: [0x25, 0x50, 0x44, 0x46, 0x2D]) {
            return "application/pdf"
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

    static func imageDimensions(_ source: CGImageSource) -> (UInt32, UInt32) {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = properties[kCGImagePropertyPixelHeight] as? NSNumber
        else {
            return (0, 0)
        }
        let pixelWidth = UInt32(clamping: width.uint64Value)
        let pixelHeight = UInt32(clamping: height.uint64Value)
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if (5 ... 8).contains(orientation) {
            return (pixelHeight, pixelWidth)
        }
        return (pixelWidth, pixelHeight)
    }

    static func displayPreviewData(source: CGImageSource?) -> Data? {
        guard let source else { return nil }
        return encodedThumbnail(
            source: source,
            maximumPixelSize: displayPreviewMaximumPixelSize,
            compressionQuality: 0.82
        )
    }

    static func previewData(source: CGImageSource?) -> Data? {
        guard let source else { return nil }
        for pixelSize in [150, 128, 96, 64] {
            for quality in [0.65, 0.5, 0.35, 0.25] {
                guard let data = encodedThumbnail(
                    source: source,
                    maximumPixelSize: pixelSize,
                    compressionQuality: quality
                ) else {
                    continue
                }
                if data.count <= Int(AXC_ATTACHMENT_PUBLIC_PREVIEW_MAX_BYTES) {
                    return data
                }
            }
        }
        return nil
    }

    static func encodedThumbnail(
        source: CGImageSource,
        maximumPixelSize: Int,
        compressionQuality: CGFloat
    ) -> Data? {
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
        return UIImage(cgImage: image).jpegData(compressionQuality: compressionQuality)
    }
}
