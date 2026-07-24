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
}

enum AttachmentMediaInspector {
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
        inspect(data: data, declared: declared).mediaType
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

    static func thumbnailData(for data: Data, maximumPixelSize: Int = 320) -> Data? {
        thumbnailData(
            source: CGImageSourceCreateWithData(data as CFData, nil),
            maximumPixelSize: maximumPixelSize,
            compressionQuality: 0.7
        )
    }

    static func thumbnailData(for url: URL, maximumPixelSize: Int = 320) -> Data? {
        thumbnailData(
            source: CGImageSourceCreateWithURL(url as CFURL, nil),
            maximumPixelSize: maximumPixelSize,
            compressionQuality: 0.7
        )
    }

    static func thumbnailDataURI(for data: Data?) -> String? {
        guard let data else { return nil }
        let prefix = "data:image/jpeg,"
        let maximumLength = Int(AXC_MESSAGE_ATTACHMENT_THUMBNAIL_URI_MAX) - prefix.utf8.count
        for candidate in thumbnailCandidates(data) {
            let encoded = candidate.base64EncodedString()
            if encoded.utf8.count <= maximumLength {
                return prefix + encoded
            }
        }
        return nil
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
            thumbnailData: thumbnailData(
                source: source,
                maximumPixelSize: 320,
                compressionQuality: 0.7
            )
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
        return (
            UInt32(clamping: width.uint64Value),
            UInt32(clamping: height.uint64Value)
        )
    }

    static func thumbnailData(
        source: CGImageSource?,
        maximumPixelSize: Int,
        compressionQuality: CGFloat
    ) -> Data? {
        guard
            let source,
            let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
                ] as CFDictionary
            )
        else {
            return nil
        }
        return UIImage(cgImage: image).jpegData(compressionQuality: compressionQuality)
    }

    static func thumbnailCandidates(_ data: Data) -> [Data] {
        var candidates = [data]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return candidates
        }
        for pixelSize in [192, 128, 96] {
            for quality in [0.6, 0.4, 0.25] {
                if let candidate = thumbnailData(
                    source: source,
                    maximumPixelSize: pixelSize,
                    compressionQuality: quality
                ) {
                    candidates.append(candidate)
                }
            }
        }
        return candidates
    }
}
