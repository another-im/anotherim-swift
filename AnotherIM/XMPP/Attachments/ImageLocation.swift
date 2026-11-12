import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Where a picture was taken, taken out of it before it leaves (audit
/// 2026-11-12, #4): a camera photo carries its GPS position in its EXIF
/// (and often in its XMP), a picture someone tagged carries a city and a
/// country in its IPTC, and the share sent all of it to every reader and
/// the upload host -- from the photo picker, the HEIC to JPEG conversion,
/// a paste and a file that is a picture alike.
///
/// The picture is copied without its location, its pixels untouched where
/// ImageIO can (`CGImageDestinationCopyImageSource`: a JPEG, a PNG, a
/// HEIC), decoded and written again without it where it cannot.
/// The rest of its metadata goes with it, its orientation among it. A
/// picture with nothing to take out is left alone.
enum ImageLocation {
    /// The metadata paths that say where: EXIF's GPS block as XMP holds it,
    /// IPTC's city, region and country (IIM and Core), and IPTC
    /// Extension's places shown and created.
    private static let tagPrefixes = ["exif:GPS", "exifEX:GPS"]
    private static let tagPaths: Set<String> = [
        "photoshop:City", "photoshop:State", "photoshop:Country",
        "Iptc4xmpCore:Location", "Iptc4xmpCore:CountryCode",
        "Iptc4xmpExt:LocationCreated", "Iptc4xmpExt:LocationShown"
    ]
    /// The IPTC properties that say where.
    private static var iptcKeys: [CFString] {
        [
            kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
            kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName
        ]
    }

    enum Failure: Error {
        /// The copy still said where, or could not be written: the file is
        /// not sent rather than sent with it.
        case notRemoved
    }

    /// Whether any frame of the picture says where it was taken.
    static func isRecorded(in source: CGImageSource) -> Bool {
        (0 ..< CGImageSourceGetCount(source)).contains { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty { return true }
            if let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any], iptcKeys.contains(where: { iptc[$0] != nil }) {
                return true
            }
            guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) else { return false }
            return !paths(in: metadata).isEmpty
        }
    }

    /// The picture at `url` written to `destinationURL` without its
    /// location, and the type written (the picture's own, else PNG when
    /// ImageIO cannot write its type); `nil`, with nothing written, when
    /// it is not a picture or says nothing of where.
    static func removed(fromFileAt url: URL, to destinationURL: URL) throws -> UTType? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source),
              CGImageSourceGetCount(source) > 0,
              isRecorded(in: source)
        else { return nil }
        let writable = (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(type as String)
        if writable, CGImageSourceGetCount(source) == 1, copy(source, type: type, to: destinationURL) {
            return UTType(type as String)
        }
        // Decoded and written again: a type ImageIO cannot copy (or one of
        // several frames, a GIF), or a copy that kept something (iOS's PNG
        // copy keeps the eXIf chunk's GPS).
        let target = writable ? type : UTType.png.identifier as CFString
        guard reencode(source, type: target, to: destinationURL) else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw Failure.notRemoved
        }
        return UTType(target as String)
    }

    /// The pixels as they are, the metadata without the location.
    private static func copy(_ source: CGImageSource, type: CFString, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else { return false }
        var options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap(withoutLocation) {
            // Not merged: what is given is all the copy carries.
            options[kCGImageDestinationMetadata] = metadata
            options[kCGImageDestinationMergeMetadata] = false
        }
        return CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) && isClean(url)
    }

    /// `metadata` less the tags that say where.
    private static func withoutLocation(_ metadata: CGImageMetadata) -> CGMutableImageMetadata? {
        guard let mutable = CGImageMetadataCreateMutableCopy(metadata) else { return nil }
        for path in paths(in: metadata) {
            CGImageMetadataRemoveTagWithPath(mutable, nil, path as CFString)
        }
        return mutable
    }

    /// Every frame decoded and written again with the metadata less the
    /// location (`AddImageFromSource` would carry the source's XMP and IPTC
    /// over whatever it is told), its orientation given again.
    private static func reencode(_ source: CGImageSource, type: CFString, to url: URL) -> Bool {
        let count = CGImageSourceGetCount(source)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, count, nil) else { return false }
        if let container = CGImageSourceCopyProperties(source, nil) {
            CGImageDestinationSetProperties(destination, container)
        }
        for index in 0 ..< count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return false }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            var options: [CFString: Any] = [:]
            for key in [kCGImagePropertyOrientation, kCGImagePropertyGIFDictionary, kCGImagePropertyPNGDictionary] {
                options[key] = properties[key]
            }
            let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil).flatMap(withoutLocation)
            CGImageDestinationAddImageAndMetadata(destination, image, metadata, options as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) && isClean(url)
    }

    /// Whether what was written says nothing of where.
    private static func isClean(_ url: URL) -> Bool {
        guard let written = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(written) > 0 else { return false }
        return !isRecorded(in: written)
    }

    /// The top-level tags of `metadata` that say where.
    private static func paths(in metadata: CGImageMetadata) -> [String] {
        let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
        return tags.compactMap { tag in
            guard let prefix = CGImageMetadataTagCopyPrefix(tag) as String?,
                  let name = CGImageMetadataTagCopyName(tag) as String?
            else { return nil }
            let path = prefix + ":" + name
            return tagPaths.contains(path) || tagPrefixes.contains(where: path.hasPrefix) ? path : nil
        }
    }
}
